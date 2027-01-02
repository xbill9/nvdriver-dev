#!/bin/bash
# The cloud side of a rig, on Compute Engine, EC2 or Azure (CLOUD in rig.env). Run on your own machine.
#   vm.sh create     new Debian 13 VM with the rig's card
#   vm.sh attach     Compute Engine T4 only: turn an existing, stopped VM into an N1 with one T4
#   vm.sh start|stop|status
#   vm.sh login      open one shared SSH connection, lasts 4 hours; answers OS Login two-factor once on Google Cloud
#   vm.sh run CMD    run a command over that connection
#   vm.sh push|pull  copy this rig to the VM | copy runs/ back
#   vm.sh guard      power the VM off after MAX_MINUTES
set -euo pipefail
. "$(dirname "$0")/common.sh"
SOCK=$HOME/.ssh/rig-$VM.sock
up() { ssh -S "$SOCK" -O check rig 2>/dev/null || die "no shared connection: run 'make login' in a terminal first"; }
share=(-M -S "$SOCK" -o ControlPersist=4h -o ServerAliveInterval=30 -N -f)

# ── Compute Engine ──
gcp() {
  local G=(--zone "$ZONE" --project "$PROJECT") A=()
  get() { gcloud compute instances describe "$VM" "${G[@]}" --format="value($1)"; }
  case $1 in
    create)
      # G2 machine types include their L4; an N1 takes the T4 as an extra.
      [ -z "${ACCELERATOR:-}" ] || A=(--accelerator "type=$ACCELERATOR,count=1")
      gcloud compute instances create "$VM" "${G[@]}" --machine-type "$MACHINE_TYPE" "${A[@]}" --maintenance-policy TERMINATE \
        --image-family debian-13 --image-project debian-cloud --boot-disk-size 100GB --boot-disk-type pd-balanced \
        --no-shielded-secure-boot ;;
    attach)
      [ "${ACCELERATOR:-}" = nvidia-tesla-t4 ] || die "attach is for the T4; a $GPU_NAME comes with its machine type: make create"
      # Order matters: E2 accepts neither TERMINATE nor a GPU, so the machine type changes first.
      [ "$(get status)" = TERMINATED ] || die "$VM must be stopped"
      [ "$(get 'machineType.basename()')" = "$MACHINE_TYPE" ] || gcloud compute instances set-machine-type "$VM" "${G[@]}" --machine-type "$MACHINE_TYPE"
      gcloud compute instances set-scheduling "$VM" "${G[@]}" --maintenance-policy=TERMINATE
      curl -fsS -X POST -H "Authorization: Bearer $(gcloud auth print-access-token)" -H 'Content-Type: application/json' \
        "https://compute.googleapis.com/compute/v1/projects/$PROJECT/zones/$ZONE/instances/$VM/setMachineResources" \
        -d "{\"guestAccelerators\":[{\"acceleratorType\":\"projects/$PROJECT/zones/$ZONE/acceleratorTypes/$ACCELERATOR\",\"acceleratorCount\":1}]}" >/dev/null
      for _ in $(seq 20); do [[ "$(get 'guestAccelerators[].acceleratorType.basename()')" == *t4* ]] && break; sleep 2; done
      gcp status ;;
    start|stop) gcloud compute instances "$1" "$VM" "${G[@]}" ;;
    status) get 'name,status,machineType.basename(),scheduling.onHostMaintenance,guestAccelerators[].acceleratorType.basename()' ;;
    # IAP=1 goes through Google's tunnel, for a network that admits SSH only from there.
    login) gcloud compute ssh "$VM" "${G[@]}" ${IAP:+--tunnel-through-iap} -- "${share[@]}" ;;
  esac
}

# ── EC2: one instance tagged Name=$VM, SSH open to this machine's address only ──
# shellcheck disable=SC2016  # the backquotes in --query are JMESPath
aws_() {
  local id ip sg ami me root; ec2() { aws ec2 --region "$AWS_REGION" --output text "$@"; }
  find_id() { ec2 describe-instances --filters "Name=tag:Name,Values=$VM" Name=instance-state-name,Values=pending,running,stopping,stopped --query 'Reservations[].Instances[].InstanceId'; }
  one() { id=$(find_id); [ "$(wc -w <<<"$id")" = 1 ] || die "expected one instance named $VM in $AWS_REGION, found: ${id:-none}"; }
  open_ssh() {  # your address can change between sessions, so login calls this too
    # Some networks send SSH out from another address than web traffic: SSH_FROM=a.b.c.d/32 names it.
    me=${SSH_FROM:-$(curl -fsS https://checkip.amazonaws.com)/32}
    sg=$(ec2 describe-security-groups --filters "Name=group-name,Values=$VM" --query 'SecurityGroups[].GroupId')
    [ -n "$sg" ] || sg=$(ec2 create-security-group --group-name "$VM" --description "SSH to the $VM rig" --query GroupId)
    [[ " $(ec2 describe-security-groups --group-ids "$sg" --query 'SecurityGroups[].IpPermissions[].IpRanges[].CidrIp' | xargs) " == *" $me "* ]] \
      || ec2 authorize-security-group-ingress --group-id "$sg" --protocol tcp --port 22 --cidr "$me" >/dev/null
  }
  case $1 in
    create)
      id=$(find_id); [ -z "$id" ] || die "$VM already exists: $id"
      [ -f "$SSH_KEY" ] || ssh-keygen -q -t ed25519 -N '' -C "$VM" -f "$SSH_KEY"
      [ -n "$(ec2 describe-key-pairs --filters "Name=key-name,Values=$VM" --query 'KeyPairs[].KeyName')" ] \
        || ec2 import-key-pair --key-name "$VM" --public-key-material "fileb://$SSH_KEY.pub" >/dev/null
      open_ssh
      ami=$(aws ssm get-parameter --region "$AWS_REGION" --name "$AMI_PARAMETER" --query Parameter.Value --output text)
      root=$(ec2 describe-images --image-ids "$ami" --query 'Images[].RootDeviceName')
      # A shutdown inside the instance (make guard) stops it and does not terminate it.
      # One zone is often out of a GPU type, so each default subnet is tried in turn.
      local sub err; err=$(mktemp)
      for sub in $(ec2 describe-subnets --filters Name=default-for-az,Values=true --query 'Subnets[].SubnetId') ''; do
        ec2 run-instances --image-id "$ami" --instance-type "$INSTANCE_TYPE" --key-name "$VM" --security-group-ids "$sg" ${sub:+--subnet-id "$sub"} \
          --instance-initiated-shutdown-behavior stop --metadata-options HttpTokens=required \
          --block-device-mappings "DeviceName=$root,Ebs={VolumeSize=100,VolumeType=gp3,DeleteOnTermination=true}" \
          --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$VM}]" --query 'Instances[].[InstanceId,Placement.AvailabilityZone]' 2>"$err" && { rm -f "$err"; return 0; }
        grep -qE 'InsufficientInstanceCapacity|Unsupported' "$err" || { cat "$err" >&2; rm -f "$err"; return 1; }
        echo "no $INSTANCE_TYPE in ${sub:-the zone EC2 picks}" >&2
      done
      rm -f "$err"; die "no $INSTANCE_TYPE capacity in $AWS_REGION right now" ;;
    start|stop) one; ec2 "$1-instances" --instance-ids "$id" ;;
    status) one; ec2 describe-instances --instance-ids "$id" --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,State.Name,InstanceType,InstanceId,PublicIpAddress]' ;;
    login)
      one; ec2 wait instance-status-ok --instance-ids "$id"; open_ssh
      ip=$(ec2 describe-instances --instance-ids "$id" --query 'Reservations[].Instances[].PublicIpAddress')
      # The address changes at every start, so the host key is filed under the instance id.
      ssh -i "$SSH_KEY" -o IdentitiesOnly=yes -o HostKeyAlias="$id" -o StrictHostKeyChecking=accept-new "${share[@]}" "admin@$ip" ;;
    attach) die "attach is for the Compute Engine T4; here: make create" ;;
  esac
}

# ── Azure: one resource group named $VM holds the VM, its disk, network and address; SSH open to this machine's address only ──
azure() {
  local me; az_() { az "$@" --only-show-errors; }
  open_ssh() {
    me=${SSH_FROM:-$(curl -fsS https://checkip.amazonaws.com)/32}
    az_ network nsg rule create -g "$VM" --nsg-name "${VM}NSG" -n ssh --priority 1000 --access Allow --protocol Tcp \
      --source-address-prefixes "$me" --destination-port-ranges 22 -o none
  }
  case $1 in
    create)
      [ "$(az_ group exists -n "$VM")" = false ] || die "resource group $VM already exists"
      [ -f "$SSH_KEY" ] || ssh-keygen -q -t ed25519 -N '' -C "$VM" -f "$SSH_KEY"
      az_ group create -n "$VM" -l "$LOCATION" -o none
      # Secure Boot would refuse nvidia_rs.ko, which is not signed.
      az_ vm create -g "$VM" -n "$VM" --size "$VM_SIZE" --image "$IMAGE" --admin-username rig --ssh-key-values "$SSH_KEY.pub" \
        --os-disk-size-gb 100 --storage-sku Premium_LRS --security-type TrustedLaunch --enable-secure-boot false --enable-vtpm true \
        --nsg-rule NONE --public-ip-sku Standard --query '[powerState,location,publicIpAddress]' -o tsv
      open_ssh ;;
    start) az_ vm start -g "$VM" -n "$VM" ;;
    stop) az_ vm deallocate -g "$VM" -n "$VM" ;;        # a VM that is only shut down keeps billing
    status) az_ vm show -d -g "$VM" -n "$VM" --query '[name,powerState,hardwareProfile.vmSize,publicIps]' -o tsv ;;
    guard) az_ vm auto-shutdown -g "$VM" -n "$VM" --time "$(date -u -d "+$MAX_MINUTES minutes" +%H%M)" --query '[status,dailyRecurrence.time,timeZoneId]' -o tsv ;;
    login)
      open_ssh
      ssh -i "$SSH_KEY" -o IdentitiesOnly=yes -o HostKeyAlias="$VM" -o StrictHostKeyChecking=accept-new "${share[@]}" "rig@$(az_ vm show -d -g "$VM" -n "$VM" --query publicIps -o tsv)" ;;
    attach) die "attach is for the Compute Engine T4; here: make create" ;;
  esac
}

case "${1:-}" in
  create|attach|start|stop|status) case $CLOUD in gcp) gcp "$1" ;; aws) aws_ "$1" ;; azure) azure "$1" ;; *) die "unknown CLOUD: $CLOUD" ;; esac ;;
  login) case $CLOUD in gcp) gcp login ;; aws) aws_ login ;; azure) azure login ;; esac; up; echo "connected" ;;
  run) shift; up; ssh -S "$SOCK" rig "$@" ;;
  # -h: scripts is a link to ../cloud here and must be a directory on the VM.
  push) up; tar -C "$ROOT" --exclude=.git --exclude=runs --exclude=__pycache__ -hcz . | ssh -S "$SOCK" rig 'mkdir -p ~/rig && tar -xz -C ~/rig' ;;
  pull) up; mkdir -p "$ROOT/runs"; ssh -S "$SOCK" rig 'tar -C ~/rig -cz runs' | tar -xz -C "$ROOT" ;;
  guard) if [ "$CLOUD" = azure ]; then azure guard; exit; fi   # a shutdown inside an Azure VM would leave it billing
    up; ssh -S "$SOCK" rig "for _ in \$(seq 60); do sudo shutdown -h +$MAX_MINUTES && exit; echo 'waiting: a package upgrade blocks shutdown'; sleep 10; done; exit 1" ;;
  *) sed -n '2,10p' "$0"; exit 2 ;;
esac
