variable "aws_profile" {
  description = "AWS CLI profile of the account to deploy into (~/.aws/config). Also used for the cluster tokens."
  type        = string
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  description = "EKS cluster name; also the prefix of most other resource names."
  type        = string
  default     = "forever"
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version (a version in standard support; upgrade one minor version at a time)."
  type        = string
  default     = "1.37"
}

variable "domain" {
  description = "Optional apex domain (e.g. example.com) in a Route 53 hosted zone of this account. When set together with hosted_zone_id: an ACM certificate for <domain> and www.<domain>, game.<domain> -> the game NLB's Elastic IPs, and (with website_alb_ready) <domain>/www.<domain> -> the website's ALB."
  type        = string
  default     = ""
}

variable "hosted_zone_id" {
  description = "Optional Route 53 hosted zone ID of var.domain."
  type        = string
  default     = ""
}

variable "website_alb_ready" {
  description = "Second apply, once the website's Ingress has created its ALB (named forever-web): point <domain> and www.<domain> at it. Needs domain and hosted_zone_id."
  type        = bool
  default     = false
}

variable "node_instance_type" {
  description = "Node instance type. t4g.large (2 vCPU, 8 GiB, arm64): worldserver with ~220 bots takes ~3.8 GB and MySQL ~1 GB, so two of these leave room for the system pods and a node drain. Must match node_ami_type's architecture."
  type        = string
  default     = "t4g.large"
}

variable "node_ami_type" {
  description = "EKS managed node group AMI type (AL2023_ARM_64_STANDARD for Graviton, AL2023_x86_64_STANDARD for x86)."
  type        = string
  default     = "AL2023_ARM_64_STANDARD"
}

variable "node_count" {
  description = "Number of nodes (fixed size: min = max = desired)."
  type        = number
  default     = 2
}

variable "node_disk_size_gb" {
  description = "Root volume of each node (container images; the server image is ~1.5 GB)."
  type        = number
  default     = 40
}

variable "ecr_keep_images" {
  description = "Tagged images kept per ECR repository (older ones expire)."
  type        = number
  default     = 15
}

variable "github_repositories" {
  description = "GitHub repositories (owner/name) whose Actions may push to the ECR repositories, from any branch."
  type        = list(string)
  default     = ["blairham/ForeverCore", "blairham/ForeverCoreClient"]
}

variable "create_github_oidc_provider" {
  description = "Create the account's GitHub Actions OIDC provider (token.actions.githubusercontent.com). False (default) looks up the existing one: accounts that already use GitHub Actions usually have it, and an account holds only one per URL. True only for an account without one."
  type        = bool
  default     = false
}

variable "mysql_snapshot_retention" {
  description = "Daily EBS snapshots of the MySQL volume to keep (Data Lifecycle Manager)."
  type        = number
  default     = 7
}

variable "allow_destroy_with_data" {
  description = "Let terraform destroy delete a non-empty data bucket and ECR repositories with images in them. Leave false until you mean to tear everything down."
  type        = bool
  default     = false
}

variable "environment" {
  description = "Environment tag (resources are tagged Project / Environment / ManagedBy / Platform / Cluster)."
  type        = string
  default     = "dev"
}

variable "platform" {
  description = "Platform tag: groups this stack in cost reports."
  type        = string
  default     = "games"
}

variable "tags" {
  description = "Extra tags for every resource."
  type        = map(string)
  default     = {}
}
