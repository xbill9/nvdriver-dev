# Checks for the whole tree, no GPU and no cloud account needed. Rig commands are in each rig directory.
.PHONY: test lint
test: ; python3 -m unittest discover -s tests
lint: ; shellcheck -x -P cloud cloud/*.sh && python3 -m compileall -q cloud tests
