{{/*
Seconds between SIGTERM and SIGKILL for one worker, from its full command line.
Laravel uses 60 seconds without --timeout, and no limit with --timeout=0.
*/}}
{{- define "laravel-worker.gracePeriod" -}}
{{- $timeout := 60 -}}
{{- range regexFindAll "--timeout[= ][0-9]+" (join " " .command) -1 -}}
{{- $timeout = regexFind "[0-9]+$" . | int -}}
{{- end -}}
{{- $given := .root.Values.terminationGracePeriodSeconds -}}
{{- if kindIs "invalid" $given -}}
{{- if eq $timeout 0 -}}
{{- fail "--timeout=0 lets a job run for ever: set terminationGracePeriodSeconds to the time a stopping worker may take" -}}
{{- end -}}
{{- add $timeout 10 -}}
{{- else if and (gt $timeout 0) (le (int $given) $timeout) -}}
{{- fail (printf "terminationGracePeriodSeconds (%d) must be longer than --timeout (%d), or a stop kills running jobs" (int $given) $timeout) -}}
{{- else -}}
{{- int $given -}}
{{- end -}}
{{- end -}}

{{/* emails_high and "high,default" are fine as queues, but not as names of objects. */}}
{{- define "laravel-worker.slug" -}}
{{- regexReplaceAll "[^a-z0-9]+" (lower .) "-" | trimAll "-" -}}
{{- end -}}
