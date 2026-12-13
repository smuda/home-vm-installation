# Each VM folder (any directory holding *.pkr.hcl) owns its own
# Makefile; the root only fans out.
VM_DIRS := $(sort $(patsubst %/,%,$(dir $(wildcard */*.pkr.hcl))))

.PHONY: init lint test

init lint test:
	@for d in $(VM_DIRS); do \
		$(MAKE) -C $$d $@ || exit 1; \
	done
