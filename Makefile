HELM   ?= helm
CHARTS := php-fpm go-microservice laravel-worker

.PHONY: deps lint unit test runtime api

deps: ## put charts/common into the other charts
	for c in $(CHARTS); do $(HELM) dependency build charts/$$c || exit 1; done

lint: deps
	$(HELM) lint --strict charts/php-fpm         -f examples/laravel-app-values.yaml
	$(HELM) lint --strict charts/go-microservice -f examples/go-api-values.yaml
	$(HELM) lint --strict charts/laravel-worker  -f examples/worker-values.yaml

unit: deps ## needs the helm-unittest plugin
	$(HELM) unittest $(addprefix charts/,$(CHARTS))

test: lint unit

runtime: deps ## needs nginx and PHP-FPM 8
	tests/php_runtime.py

api: deps ## needs ASSETS, see tests/api_server.sh
	tests/api_server.sh
