{{/*
Expand the name of the chart.
*/}}
{{- define "akash-gateway.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "akash-gateway.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "akash-gateway.labels" -}}
helm.sh/chart: {{ include "akash-gateway.chart" . }}
app.kubernetes.io/name: {{ include "akash-gateway.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "akash-gateway.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
  Ingress base for the https-wildcard host: explicit gateway.https.domain, else top-level domain
  (same as akash-provider), else a placeholder.
*/}}
{{- define "akash-gateway.ingressBaseDomain" -}}
{{- .Values.gateway.https.domain | default .Values.domain | default "example.com" -}}
{{- end -}}

{{/*
  Host for https-wildcard: full wildcardHostname, or *.ingress.<ingressBaseDomain>.
*/}}
{{- define "akash-gateway.wildcardListenerHostname" -}}
{{- if .Values.gateway.https.wildcardHostname -}}
{{- .Values.gateway.https.wildcardHostname -}}
{{- else -}}
{{- printf "*.ingress.%s" (include "akash-gateway.ingressBaseDomain" .) -}}
{{- end -}}
{{- end -}}

{{/*
  Non-empty while the Gateway is on NGINX Gateway Fabric, i.e. not on the Envoy Gateway class.
  The gateway.nginx.org policies render only then: Envoy Gateway ignores them, and their CRDs go
  away once NGINX Gateway Fabric is uninstalled.
*/}}
{{- define "akash-gateway.nginxClass" -}}
{{- if ne .Values.gateway.gatewayClassName .Values.envoy.gatewayClassName -}}true{{- end -}}
{{- end -}}

{{/*
  GatewayClass of the live Gateway, or empty on install and in `helm template`.
*/}}
{{- define "akash-gateway.liveClass" -}}
{{- $live := lookup "gateway.networking.k8s.io/v1" "Gateway" .Release.Namespace .Values.gateway.name -}}
{{- if $live -}}{{- $live.spec.gatewayClassName -}}{{- end -}}
{{- end -}}

{{/*
  Non-empty when this upgrade moves the live Gateway to Envoy Gateway and migration.enabled:
  the pre- and post-upgrade hooks in migration.yaml then migrate the tenant routes and stop
  NGINX Gateway Fabric.
*/}}
{{- define "akash-gateway.autoMigrate" -}}
{{- $live := include "akash-gateway.liveClass" . -}}
{{- if and .Values.migration.enabled $live (ne $live .Values.envoy.gatewayClassName) (eq .Values.gateway.gatewayClassName .Values.envoy.gatewayClassName) -}}true{{- end -}}
{{- end -}}

{{/*
  Shell prelude of the migration hook Jobs: Kubernetes API calls with the Job's service
  account (the provider image has curl and jq, not kubectl), and the hostname operator.
*/}}
{{- define "akash-gateway.migrationPrelude" -}}
set -euo pipefail
SA=/var/run/secrets/kubernetes.io/serviceaccount
TOKEN=$(cat "$SA/token")
API=https://kubernetes.default.svc
OP_NS={{ .Values.migration.hostnameOperator.namespace | quote }}
OP_NAME={{ .Values.migration.hostnameOperator.deployment | quote }}
OP_CM={{ .Values.migration.hostnameOperator.configMap | quote }}
GW_NS={{ .Release.Namespace | quote }}
GW_NAME={{ .Values.gateway.name | quote }}
REPLICAS_ANNOTATION=akash.network/gateway-migration-replicas
log() { echo "$(date -u +%H:%M:%S) $*"; }
kapi() { local method=$1 path=$2; shift 2; curl -sS --fail-with-body --cacert "$SA/ca.crt" -H "Authorization: Bearer $TOKEN" -X "$method" "$API$path" "$@"; }
kpatch() { kapi PATCH "$1" -H 'Content-Type: application/merge-patch+json' -d "$2" >/dev/null; }
op_path() { echo "/apis/apps/v1/namespaces/$OP_NS/deployments/$OP_NAME"; }
scale_operator() { kpatch "$(op_path)/scale" "{\"spec\":{\"replicas\":$1}}"; log "hostname operator scaled to $1"; }
operator_pods() {
  local sel
  sel=$(kapi GET "$(op_path)" | jq -r '.spec.selector.matchLabels | to_entries | map("\(.key)=\(.value)") | join(",")')
  # Only pods that can still run count: a leftover Succeeded or Failed pod of an old ReplicaSet
  # matches the labels too and would never go away.
  kapi GET "/api/v1/namespaces/$OP_NS/pods?labelSelector=$sel" \
    | jq '[.items[] | select(.status.phase == "Pending" or .status.phase == "Running")] | length'
}
{{- end -}}
