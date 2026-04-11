# k8s-helm-charts

Production Helm charts for deploying PHP-FPM apps, Go microservices, and Laravel queue workers on Kubernetes. Includes HPA, ConfigMap, and Secret management.

[![Helm](https://img.shields.io/badge/Helm-3-blue)](https://helm.sh)
[![Kubernetes](https://img.shields.io/badge/Kubernetes-1.28+-green)](https://kubernetes.io)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

## Charts

| Chart | Description |
|-------|-------------|
| `charts/php-fpm` | PHP 8.x app + Nginx sidecar |
| `charts/go-microservice` | Go binary service |
| `charts/laravel-worker` | Laravel queue:work pods |

## Quick Start

```bash
# Add repo
helm repo add kasidit https://kasidit-wansudon.github.io/k8s-helm-charts

# Install PHP-FPM app
helm install my-app kasidit/php-fpm \
  --namespace production \
  --values laravel-app-values.yaml

# Install Go microservice
helm install my-service kasidit/go-microservice \
  --namespace production \
  --values go-api-values.yaml
```

## PHP-FPM Chart values.yaml

```yaml
# laravel-app-values.yaml
replicaCount: 2

image:
  repository: my-registry/my-laravel-app
  tag: "1.0.0"
  pullPolicy: IfNotPresent

service:
  port: 80

nginx:
  enabled: true
  config: |
    server {
      listen 80;
      root /var/www/html/public;
      index index.php;
      location ~ \.php$ {
        fastcgi_pass 127.0.0.1:9000;
        fastcgi_index index.php;
      }
    }

env:
  APP_ENV: production
  DB_HOST: mysql-service
  DB_DATABASE: myapp

envFromSecret:
  DB_PASSWORD: mysql-secret/password
  APP_KEY: laravel-secret/app-key

hpa:
  enabled: true
  minReplicas: 2
  maxReplicas: 10
  targetCPUUtilizationPercentage: 70

resources:
  requests:
    cpu: "250m"
    memory: "256Mi"
  limits:
    cpu: "1000m"
    memory: "512Mi"

livenessProbe:
  httpGet:
    path: /health
    port: 80
  initialDelaySeconds: 30

readinessProbe:
  httpGet:
    path: /health
    port: 80
  initialDelaySeconds: 10
```

## Go Microservice values.yaml

```yaml
# go-api-values.yaml
replicaCount: 3

image:
  repository: my-registry/my-go-service
  tag: "1.0.0"

service:
  port: 8080

hpa:
  enabled: true
  minReplicas: 2
  maxReplicas: 20
  targetCPUUtilizationPercentage: 60

resources:
  requests:
    cpu: "100m"
    memory: "64Mi"
  limits:
    cpu: "500m"
    memory: "256Mi"
```

## Laravel Worker Chart

```yaml
# Laravel queue worker (no HTTP service needed)
replicaCount: 2
command: ["php", "artisan", "queue:work", "--tries=3", "--timeout=90"]

queues:
  - name: high
    replicas: 2
  - name: default
    replicas: 2
  - name: low
    replicas: 1
```

## Template Structure

```
k8s-helm-charts/
├── charts/
│   ├── php-fpm/
│   │   ├── Chart.yaml
│   │   ├── values.yaml
│   │   └── templates/
│   │       ├── deployment.yaml
│   │       ├── service.yaml
│   │       ├── configmap.yaml
│   │       ├── hpa.yaml
│   │       └── ingress.yaml
│   ├── go-microservice/
│   └── laravel-worker/
└── examples/
```

## Related Projects

- [docker-compose-lib](https://github.com/kasidit-wansudon/docker-compose-lib)
- [ci-pipeline-templates](https://github.com/kasidit-wansudon/ci-pipeline-templates)

## License

MIT
