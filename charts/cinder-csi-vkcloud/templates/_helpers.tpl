{{- define "cinder-csi-vkcloud.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{- end }}

{{- define "cinder-csi-vkcloud.secretName" -}}
{{- index .Values "openstack-cinder-csi" "secret" "name" }}
{{- end }}

{{- define "cinder-csi-vkcloud.secretFilename" -}}
{{- index .Values "openstack-cinder-csi" "secret" "filename" }}
{{- end }}

{{- define "cinder-csi-vkcloud.validate" -}}
{{- $up := index .Values "openstack-cinder-csi" }}
{{- if not $up.secret.enabled }}
{{- fail "openstack-cinder-csi.secret.enabled must be true: cloud.conf is mounted from a Secret" }}
{{- end }}
{{- if $up.secret.create }}
{{- fail "openstack-cinder-csi.secret.create must be false: use cloudConfig.mode instead" }}
{{- end }}
{{- if not (has .Values.cloudConfig.mode (list "create" "existingSecret" "externalSecret")) }}
{{- fail "cloudConfig.mode must be one of: create, existingSecret, externalSecret" }}
{{- end }}
{{- if ne .Values.cloudConfig.mode "existingSecret" }}
{{- range $k := list "authURL" "region" "projectID" "userDomainName" }}
{{- if not (index $.Values.openstack $k) }}
{{- fail (printf "openstack.%s is required" $k) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{- define "cinder-csi-vkcloud.escape" -}}
{{- . | replace "\\" "\\\\" | replace "\"" "\\\"" }}
{{- end }}

{{/*
cloud.conf body. Expects a dict with "root" (the chart context), "username" and "password",
both already rendered as they must appear in the file.
*/}}
{{- define "cinder-csi-vkcloud.cloudConf" -}}
{{- $o := .root.Values.openstack -}}
[Global]
auth-url={{ $o.authURL }}
username={{ .username }}
password="{{ .password }}"
user-domain-name={{ $o.userDomainName }}
tenant-id={{ $o.projectID }}
region={{ $o.region }}
{{- with $o.caFile }}
ca-file={{ . }}
{{- end }}

[BlockStorage]
rescan-on-resize=true
{{- range $o.blockStorageExtra }}
{{ . }}
{{- end }}

[Metadata]
search-order={{ $o.metadataSearchOrder }}
{{- end }}
