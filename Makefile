ENV ?= staging
REV ?=
TAG ?=

.DEFAULT_GOAL := help
.PHONY: help cluster test lint deploy promote rollback history status

help: ## Show targets
	@grep -E '^[a-z]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-10s %s\n", $$1, $$2}'

cluster: ## Start local minikube cluster (profile ship-it)
	minikube start -p ship-it

test: ## Run unit tests in Docker
	docker build --target test .

lint: ## helm lint + render both envs
	helm lint deploy/helm/ship-it --set image.tag=lint
	helm template ship-it deploy/helm/ship-it -f deploy/envs/staging.yaml --set image.tag=lint >/dev/null
	helm template ship-it deploy/helm/ship-it -f deploy/envs/production.yaml --set image.tag=lint >/dev/null

deploy: ## Deploy: make deploy ENV=staging TAG=<sha>
	scripts/deploy.sh $(ENV) $(TAG)

promote: ## Promote staging tag to production (manual gate)
	scripts/promote.sh

rollback: ## Roll back: make rollback ENV=staging [REV=n]
	scripts/rollback.sh $(ENV) $(REV)

history: ## Release history: make history ENV=staging
	helm history ship-it -n $(ENV) --max 5

status: ## Pods in both namespaces
	kubectl get pods -n staging
	kubectl get pods -n production
