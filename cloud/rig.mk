# One Makefile for every cloud rig; each rig includes it. `make test` and `make lint` are at the top of the repository.
# On your machine: create/attach, start, login, guard, push, then remote-setup, remote-check, remote-ab, pull, stop.
# On the VM: setup, rs, stock, check, serve, ab.
.DEFAULT_GOAL := help
.PHONY: help create attach start stop status login guard push pull remote-setup remote-check remote-ab setup rs stock check serve ab
help: ; @sed -n '1,3p' scripts/rig.mk
create attach start stop status login guard push pull: ; scripts/vm.sh $@
remote-setup: push ; scripts/vm.sh run 'cd ~/rig && scripts/setup.sh'
remote-check: push ; scripts/vm.sh run 'cd ~/rig && scripts/switch.sh rs && scripts/check.sh'
remote-ab: push ; scripts/vm.sh run 'cd ~/rig && nohup scripts/ab.sh > ab.out 2>&1 < /dev/null & echo started: ~/rig/ab.out'
setup check serve ab: ; scripts/$@.sh
rs stock: ; scripts/switch.sh $@
