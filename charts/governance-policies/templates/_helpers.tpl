{{/* Matches Pods outside the exempt namespaces. Kyverno derives the rules for
     Deployments, Jobs and the other controllers from this. */}}
{{- define "governance.match" -}}
match:
  any:
    - resources:
        kinds:
          - Pod
        {{- with .Values.excludedNamespaces }}
        namespaceSelector:
          matchExpressions:
            - key: kubernetes.io/metadata.name
              operator: NotIn
              values:
                {{- toYaml . | nindent 16 }}
        {{- end }}
{{- end }}

{{- define "governance.annotations" -}}
policies.kyverno.io/title: {{ .title }}
policies.kyverno.io/category: {{ .category }}
policies.kyverno.io/severity: {{ .severity }}
policies.kyverno.io/subject: Pod
policies.kyverno.io/description: {{ .description | quote }}
{{- end }}
