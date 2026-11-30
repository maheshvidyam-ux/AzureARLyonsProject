variable "subscription_id" {
  type        = string
  description = "Target Azure subscription id."
}

variable "location" {
  type    = string
  default = "eastus"
}

variable "environment" {
  type    = string
  default = "uat"
}

variable "name_suffix" {
  type        = string
  description = "Short lowercase-alphanumeric token (3-6 chars) to make globally-unique names unique."
}

variable "image_tag" {
  type        = string
  description = "Container image tag to deploy for web/api/workers. Empty = placeholder image (infra-only apply)."
  default     = ""
}

# Mailboxes the scheduled poll job delta-queries. Empty disables that side.
variable "ar_mailbox" {
  type    = string
  default = ""
}
variable "ap_mailbox" {
  type    = string
  default = ""
}

# Operational store (reviewer/upload DB) — the EXISTING SQL database in Fabric (reused, not created
# here). Entra auth (not secrets).
variable "fabric_sql_server" {
  type        = string
  description = "Fabric SQL server FQDN for the operational DB (mssql, Entra auth)."
}
variable "fabric_sql_database" {
  type        = string
  description = "Fabric SQL database name for the operational DB."
}

# ERP validation masters (Fabric Lakehouse SQL endpoint). Empty = matching deferred, AP uploads off.
variable "lakehouse_sql_server" {
  type    = string
  default = ""
}
variable "lakehouse_sql_database" {
  type    = string
  default = ""
}

# Existing Azure AI resources (reused, not created here). Endpoints drive the app; the account ids
# scope the data-plane role grants for the app managed identities.
variable "doc_intel_endpoint" {
  type        = string
  description = "Document Intelligence endpoint (e.g. https://di-xxx.cognitiveservices.azure.com/)."
}
variable "doc_intel_account_id" {
  type        = string
  description = "Resource id of the Document Intelligence account (for the Cognitive Services User grant)."
}
variable "ai_foundry_endpoint" {
  type        = string
  description = "Azure OpenAI endpoint (e.g. https://oai-xxx.openai.azure.com/)."
}
variable "ai_foundry_deployment" {
  type        = string
  description = "Azure OpenAI deployment name for order interpretation (e.g. gpt-4o-po)."
}
variable "ai_foundry_api_version" {
  type    = string
  default = "2024-10-21"
}
variable "ai_foundry_invoice_deployment" {
  type        = string
  description = "Optional separate deployment for invoice interpretation. Empty = reuse the order deployment."
  default     = ""
}
variable "openai_account_id" {
  type        = string
  description = "Resource id of the Azure OpenAI account (for the Cognitive Services OpenAI User grant)."
}
