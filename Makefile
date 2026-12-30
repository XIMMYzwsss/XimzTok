IPA ?= $(firstword $(wildcard ipa/*.ipa))

.PHONY: release
release:
	bash ./scripts/pipeline.sh $(IPA)
