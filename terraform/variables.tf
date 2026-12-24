variable "aws_region" {
  description = "AWS Region used for the EKS cluster."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Name prefix used for project resources."
  type        = string
  default     = "job-tracker"
}

variable "cluster_version" {
  description = "Kubernetes version for Amazon EKS."
  type        = string
  default     = "1.35"
}

variable "environment" {
  description = "Environment name. Use the matching file in environments/."
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be dev or prod."
  }
}

variable "vpc_cidr" {
  description = "Address range of the VPC."
  type        = string
  default     = "10.20.0.0/16"
}

variable "zone_count" {
  description = "Number of Availability Zones to use."
  type        = number
  default     = 2

  validation {
    condition     = var.zone_count >= 2 && var.zone_count <= 3
    error_message = "Use two or three zones."
  }
}

variable "deletion_protection" {
  description = "Refuse to delete the cluster and the table until this is turned off."
  type        = bool
  default     = false
}

variable "node_instance_types" {
  description = "EC2 instance types for the managed node group."
  type        = list(string)
  default     = ["t3.medium"]

  validation {
    condition     = length(var.node_instance_types) > 0 && !anytrue([for t in var.node_instance_types : can(regex("\\.(nano|micro|small)$", t))])
    error_message = "Use medium or larger instances: smaller types run out of Pod slots before the platform Pods fit."
  }
}

variable "node_min_size" {
  description = "Minimum number of worker nodes. Two keeps the platform available if a node is lost."
  type        = number
  default     = 2
}

variable "node_desired_size" {
  description = "Number of worker nodes at creation. Later changes are ignored by the EKS module."
  type        = number
  default     = 2

  validation {
    condition     = var.node_desired_size >= var.node_min_size && var.node_desired_size <= var.node_max_size
    error_message = "node_desired_size must be between node_min_size and node_max_size."
  }
}

variable "node_max_size" {
  description = "Maximum number of worker nodes."
  type        = number
  default     = 4
}

variable "cluster_endpoint_public_access_cidrs" {
  description = "CIDR blocks allowed to reach the public Kubernetes API endpoint, such as [\"203.0.113.10/32\"]."
  type        = list(string)

  validation {
    condition     = length(var.cluster_endpoint_public_access_cidrs) > 0 && alltrue([for c in var.cluster_endpoint_public_access_cidrs : can(cidrhost(c, 0)) && !endswith(c, "/0")])
    error_message = "List at least one valid CIDR block, and do not open the API to the whole internet with a /0 range."
  }
}

variable "single_nat_gateway" {
  description = "Share one NAT gateway between zones. Cheaper, but a zone failure can cut outbound access; set to false for production."
  type        = bool
  default     = true
}

variable "argocd_chart_version" {
  description = "Pinned Helm chart version used to install Argo CD."
  type        = string
  default     = "10.1.3"
}

variable "kyverno_chart_version" {
  description = "Pinned Helm chart version used to install Kyverno."
  type        = string
  default     = "3.8.2"
}
