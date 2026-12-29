SHELL := /bin/bash
APP ?= checkout

.PHONY: help up demo-blue-green demo-blue-green-auto demo-blue-green-auto-smoke-fail demo-blue-green-auto-rollback demo-canary demo-canary-rollback promote revert login status down

help:                 ## List the commands
	@grep -E '^[a-z0-9-]+:.*## ' Makefile | sed 's/:.*## /\t/'

up:                   ## Create the cluster and install everything
	@platform/up.sh

demo-blue-green:      ## Release checkout 7.1.0 to the preview Service and wait for promotion
	@demo/demo-blue-green.sh

demo-blue-green-auto: ## Release checkout 7.1.0 with smoke tests and automated promotion
	@demo/demo-blue-green-auto.sh

demo-blue-green-auto-smoke-fail: ## Release a faulty checkout 7.1.0 that fails its smoke tests
	@demo/demo-blue-green-auto-smoke-fail.sh

demo-blue-green-auto-rollback: ## Release checkout 7.1.0 that fails after promotion and rolls back
	@demo/demo-blue-green-auto-rollback.sh

demo-canary:          ## Release pricing 7.1.0 step by step (about 15 minutes)
	@demo/demo-canary.sh

demo-canary-rollback: ## Release a faulty pricing 7.1.0 and watch the analysis abort it
	@demo/demo-canary-rollback.sh

promote:              ## Promote the paused rollout (APP=checkout or APP=pricing)
	@demo/promote.sh $(APP)

revert:               ## Revert a failed release in Git (APP=pricing, the default, or APP=checkout)
	@demo/revert.sh $(if $(filter command line,$(origin APP)),$(APP),pricing)

login:                ## Log the argocd CLI in again
	@platform/login.sh

status:               ## URLs and the state of the apps
	@platform/status.sh

down:                 ## Delete the cluster
	@platform/down.sh
