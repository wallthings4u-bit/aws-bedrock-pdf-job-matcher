variable "aws_region" {
  description = "AWS region (us-west-2 supports SES Receiving + Bedrock Nova Lite in a single region)"
  type        = string
  default     = "us-west-2"
}

variable "project_name" {
  description = "Project prefix for resource naming"
  type        = string
  default     = "aws-bedrock-pdf-job-matcher"
}

variable "ses_receive_domain" {
  description = "Subdomain for receiving forwarded agent emails"
  type        = string
  sensitive   = true
}

variable "notification_email" {
  description = "Personal email address to receive AI job evaluation alerts"
  type        = string
  sensitive   = true
}

variable "line_channel_secret" {
  description = "LINE Messaging API Channel Secret for Webhook signature verification"
  type        = string
  sensitive   = true
}

variable "line_channel_access_token" {
  description = "LINE Messaging API Channel Access Token for fetching user/group names"
  type        = string
  sensitive   = true
}

variable "allowed_email_domains" {
  description = "List of allowed agent email domains (e.g. persol.co.jp)"
  type        = list(string)
  default     = ["persol.co.jp"]
}
