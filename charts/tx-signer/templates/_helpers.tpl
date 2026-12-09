{{- define "tx-signer.keyServiceNamespace" -}}
{{ default .Release.Namespace .Values.keyService.namespace }}
{{- end }}
