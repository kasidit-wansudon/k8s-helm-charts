{{/*
A scalar from values as the text the user wrote. Helm reads every number in a
values file as a float, so 1000000 would otherwise arrive as "1e+06".
*/}}
{{- define "common.text" -}}
{{- if and (kindIs "float64" .) (eq (floor .) .) -}}
{{- int64 . -}}
{{- else -}}
{{- . -}}
{{- end -}}
{{- end -}}

{{/*
env:           NAME: value
envFromSecret: NAME: secret-name/key
Prints the entries of a container's env list, sorted by name.
*/}}
{{- define "common.env" -}}
{{- range $name, $value := .Values.env }}
{{- if hasKey $.Values.envFromSecret $name }}
{{- fail (printf "%s is set in env and in envFromSecret" $name) }}
{{- end }}
- name: {{ $name }}
  value: {{ include "common.text" $value | quote }}
{{- end }}
{{- range $name, $ref := .Values.envFromSecret }}
{{- $parts := splitList "/" (toString $ref) }}
{{- if or (ne (len $parts) 2) (has "" $parts) }}
{{- fail (printf "envFromSecret.%s must be secret-name/key, got %q" $name (toString $ref)) }}
{{- end }}
- name: {{ $name }}
  valueFrom:
    secretKeyRef:
      name: {{ index $parts 0 }}
      key: {{ index $parts 1 }}
{{- end }}
{{- end -}}
