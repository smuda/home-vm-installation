# Dummy values for the variables build.sh normally supplies. validate
# parses the SSH key, so lint generates a throwaway one.
VALIDATE_ENV := \
	PKR_VAR_admin_password_hash='$$6$$dummysalt$$aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' \
	PKR_VAR_surf_password_hash='$$6$$dummysalt$$aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' \
	PKR_VAR_output_directory=/tmp/surf-validate

.PHONY: init lint test build

init:
	packer init .

lint: init
	packer fmt -check -recursive .
	@d=$$(mktemp -d "$${TMPDIR:-/tmp}/surf-lint.XXXXXX") && \
		trap 'rm -r "$$d"' EXIT && \
		ssh-keygen -q -t ed25519 -N '' -f "$$d/id" && \
		$(VALIDATE_ENV) PKR_VAR_ssh_private_key_file="$$d/id" \
		PKR_VAR_ssh_public_key="$$(cat "$$d/id.pub")" \
		packer validate -var-file=release.pkrvars.hcl .
	find . -name '*.sh' -not -path './build-reports/*' -print0 | xargs -0 shellcheck -x
	find . -name '*.json' -not -path './build-reports/*' -print0 | xargs -0 -n1 jq empty
	@if [ "$$(uname -s)" = Linux ] && command -v nft >/dev/null 2>&1; then \
		t=$$(mktemp "$${TMPDIR:-/tmp}/surf-nft.XXXXXX") && \
		trap 'rm -f "$$t"' EXIT && \
		for f in files/nftables/*.nft; do \
			sed "s/@SYSTEMD_RESOLVE_UID@/999/g" $$f >$$t && \
			sudo nft -c -f $$t || exit 1; \
		done; \
	else \
		echo "skipping nft -c: needs Linux with nft"; \
	fi

test:
	bash tests/run.sh

build:
	./build.sh
