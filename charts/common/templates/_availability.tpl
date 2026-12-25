{{/* Number of pods that always run: decides whether a disruption budget makes sense. */}}
{{- define "common.minReplicas" -}}
{{- if .Values.hpa.enabled -}}{{ int .Values.hpa.minReplicas }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{/*
Autoscaler for one container of the deployment.
Arguments: root, container (its name), resources (of that container).
*/}}
{{- define "common.hpa" -}}
{{- $hpa := .root.Values.hpa -}}
{{- if $hpa.enabled -}}
{{- $requests := .resources.requests | default dict -}}
{{- $limits := .resources.limits | default dict -}}
{{- if not (or $requests.cpu $limits.cpu) -}}
{{- fail "hpa needs resources.requests.cpu: utilization is a percentage of the request, without it the autoscaler never acts" -}}
{{- end -}}
{{- if gt (int $hpa.minReplicas) (int $hpa.maxReplicas) -}}
{{- fail (printf "hpa.minReplicas (%d) is above hpa.maxReplicas (%d)" (int $hpa.minReplicas) (int $hpa.maxReplicas)) -}}
{{- end -}}
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: {{ include "common.fullname" .root }}
  labels:
    {{- include "common.labels" .root | nindent 4 }}
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: Deployment
    name: {{ include "common.fullname" .root }}
  minReplicas: {{ int $hpa.minReplicas }}
  maxReplicas: {{ int $hpa.maxReplicas }}
  metrics:
    # Only the container that does the work counts. The average over the whole
    # pod would be diluted by its neighbours, and unknown if one of them had no
    # CPU request.
    - type: ContainerResource
      containerResource:
        name: cpu
        container: {{ .container }}
        target:
          type: Utilization
          averageUtilization: {{ int $hpa.targetCPUUtilizationPercentage }}
{{- end -}}
{{- end -}}

{{/*
A node drain takes one pod at a time. Left out for a single pod: there a budget
either does nothing or blocks the drain for good.
*/}}
{{- define "common.pdb" -}}
{{- if gt (int (include "common.minReplicas" .)) 1 -}}
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ include "common.fullname" . }}
  labels:
    {{- include "common.labels" . | nindent 4 }}
spec:
  maxUnavailable: 1
  selector:
    matchLabels:
      {{- include "common.selectorLabels" . | nindent 6 }}
{{- end -}}
{{- end -}}

{{- define "common.service" -}}
apiVersion: v1
kind: Service
metadata:
  name: {{ include "common.fullname" . }}
  labels:
    {{- include "common.labels" . | nindent 4 }}
spec:
  type: {{ .Values.service.type }}
  selector:
    {{- include "common.selectorLabels" . | nindent 4 }}
  ports:
    - name: http
      port: {{ int .Values.service.port }}
      targetPort: http
{{- end -}}
