{{- define "php-fpm.maxChildren" -}}
{{- $limit := (.Values.resources.limits | default dict).memory -}}
{{- if .Values.fpm.maxChildren -}}
{{- int .Values.fpm.maxChildren -}}
{{- else if $limit -}}
{{- $free := subf (include "common.bytes" $limit | float64) 67108864 -}}
{{- $n := divf $free (include "common.bytes" .Values.fpm.workerMemory | float64) | floor | int -}}
{{- if lt $n 1 -}}
{{- fail (printf "resources.limits.memory %v leaves no room for a PHP process of %v" $limit .Values.fpm.workerMemory) -}}
{{- end -}}
{{- $n -}}
{{- else -}}
{{- fail "set resources.limits.memory or fpm.maxChildren: the number of PHP processes depends on it" -}}
{{- end -}}
{{- end -}}

{{/* How long PHP-FPM outlives nginx, so that nginx can hand over its last requests. */}}
{{- define "php-fpm.handover" -}}2{{- end -}}

{{- define "php-fpm.server" -}}
server {
    listen {{ .Values.nginx.port }};
    server_name _;
    root {{ .Values.documentRoot }};
    index index.php index.html;
    client_max_body_size {{ .Values.nginx.maxBodySize }};
    server_tokens off;

    # Redirects by nginx (/docs -> /docs/) must not name its own port.
    absolute_redirect off;

    location / {
        try_files $uri $uri/ /index.php?$query_string;
    }

    # .env, .git, .htaccess
    location ~ /\.(?!well-known/) {
        return 404;
    }

    # Only scripts that exist: /upload.jpg/x.php must not run upload.jpg.
    location ~ \.php$ {
        try_files $uri =404;
        include /etc/nginx/fastcgi_params;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        fastcgi_param HTTP_PROXY "";
        fastcgi_pass 127.0.0.1:9000;
        fastcgi_read_timeout {{ .Values.requestTimeoutSeconds }}s;
    }
}
{{- end -}}
