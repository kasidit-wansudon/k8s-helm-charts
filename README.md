# k8s-helm-charts

Three Helm charts for the usual parts of a PHP and Go backend. Each one takes care of the details that hurt in production and are rarely in a first chart: how a pod stops, how much memory it may use, and what a failed probe should do.

| Chart | Runs |
|---|---|
| [`charts/php-fpm`](charts/php-fpm/values.yaml) | A PHP application: PHP-FPM and nginx in one pod, Service, optional autoscaler and Ingress |
| [`charts/go-microservice`](charts/go-microservice/values.yaml) | A Go program with a Service and an optional autoscaler |
| [`charts/laravel-worker`](charts/laravel-worker/values.yaml) | `queue:work`, one Deployment per queue |

Works with Helm 3 and 4 (tested with 3.22 and 4.3). Needs Kubernetes 1.30 or newer.

## Quick start

The charts are not in a chart repository; you install them from a clone.

```bash
git clone https://github.com/kasidit-wansudon/k8s-helm-charts
cd k8s-helm-charts
make deps     # puts the shared templates of charts/common into each chart

# Look at the result first ...
helm template my-app charts/php-fpm -f examples/laravel-app-values.yaml

# ... then install it
helm install my-app    charts/php-fpm         -n production -f examples/laravel-app-values.yaml
helm install my-api    charts/go-microservice -n production -f examples/go-api-values.yaml
helm install my-worker charts/laravel-worker  -n production -f examples/worker-values.yaml
```

The image names in `examples/` are placeholders; the namespace and the secrets named there must exist. A misspelled value of the chart is an error, not silently ignored. Blocks that go to Kubernetes as they are, such as `resources` or the probes, are not checked by the chart.

## Configuration and secrets

```yaml
env:
  APP_ENV: production
envFromSecret:
  DB_PASSWORD: mysql-secret/password   # secret name / key
```

The charts only refer to secrets. They never create one from a value, because Helm keeps all values in the cluster and they tend to end up in git.

## php-fpm

The image is your application on top of an official `php:8.x-fpm` image, with the document root in `/var/www/html/public`. An init container copies that directory for nginx.

- **Processes fit the memory.** `pm.max_children` is the memory limit, less 64Mi, divided by `fpm.workerMemory`. With the example's 512Mi that is 7. Measure what one of your processes needs and set it.
- **One timeout, one body size.** `requestTimeoutSeconds` is the limit in nginx, in PHP-FPM and in PHP, and the time a stopping pod gets. `nginx.maxBodySize` is also the upload limit of PHP.
- **Stopping in order.** The pod serves on for `shutdownDelaySeconds`, until every node knows that it is going. Then nginx takes no new requests and finishes the ones it has, and PHP-FPM stays until nginx is gone. So during a rollout no accepted request is lost, not even one that still waits for a free process, unless it takes longer than the timeout. The wait needs `sh`, which the official PHP images have.
- **Overload is no reason for a restart.** `/livez` is answered by PHP-FPM apart from the application's processes, `/readyz` by one of them. If all are busy, the pod gets no new requests, but it is not killed on top. Both are on port 8081, which the Service does not publish.
- **nginx** sends unknown paths to `index.php`, runs only `.php` files that exist and hides dot files. `nginx.config` replaces the server block.

## go-microservice

- `GOMEMLIMIT` is set to 90% of the memory limit, so the garbage collector works harder before the kernel kills the process.
- The kubelet does the waiting before the stop, so it also works in a distroless image without a shell. The program then gets SIGTERM and `shutdownTimeoutSeconds`.
- Read-only file system, no root, no API token.

Both probes ask `/healthz` by default.

## laravel-worker

```yaml
command: ["php", "artisan", "queue:work", "--tries=3", "--timeout=90", "--max-time=3600"]
queues:
  - name: high
    replicas: 2
  - name: exports
    replicas: 1
    args: ["--timeout=900"]
```

A stopping worker finishes its job first. The chart reads the timeout from the command and gives the pod ten seconds more: 100 for `high`, 910 for `exports`. A `terminationGracePeriodSeconds` that would kill a job is refused. For another command, such as `horizon`, set it yourself.

Two things are up to you: the image needs the `pcntl` extension, and `retry_after` in `config/queue.php` must be longer than the longest `--timeout`, or a job is handed out twice.

## Limits

- nginx listens on IPv4 only, so the php-fpm chart does not work in an IPv6-only cluster.
- Files that the application writes into the document root are not visible to nginx, and `public/storage` is a dead link there. Keep uploads in object storage.
- The autoscalers look at CPU only. Workers have none: CPU says little about a queue. [KEDA](https://keda.sh) can scale them by queue length.
- Switching `hpa.enabled` on for a running release drops it to one pod until the autoscaler acts.
- No jobs for database migrations, no network policies.
- **Not tested:** a cluster with nodes. The tests below cover the rendered objects and the nginx and PHP-FPM configuration, but no pod has been started from these charts and the init container has not run.

## Tests

```bash
make test      # helm lint, and unit tests with the helm-unittest plugin
make runtime   # the rendered configuration in a real nginx and PHP-FPM
make api       # all charts against a real Kubernetes API server
```

`make test` needs the [helm-unittest](https://github.com/helm-unittest/helm-unittest) plugin.

`make runtime` starts nginx and PHP-FPM 8 from your machine, without containers (`PHP_FPM=/path/to/php-fpm` if the one in your `PATH` is older). It checks routing, that a file with PHP code in it is not run by `/photo.jpg/x.php`, that a fully busy pod is alive but not ready, that running and waiting requests survive the stop, and that one over the limit is cut off.

`make api` needs `ASSETS`, a directory with `etcd`, `kube-apiserver` and `kubectl` as in the [envtest archives](https://github.com/kubernetes-sigs/controller-tools/releases). It starts them for a few seconds and sends everything as a dry run. It does not touch your own clusters.

## Related projects

- [docker-compose-lib](https://github.com/kasidit-wansudon/docker-compose-lib)
- [ci-pipeline-templates](https://github.com/kasidit-wansudon/ci-pipeline-templates)

## License

[MIT](LICENSE)
