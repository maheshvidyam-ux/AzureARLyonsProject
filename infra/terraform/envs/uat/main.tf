# UAT environment — stands the AR+AP platform up for user testing. Unlike envs/dev (full IaC that
# provisions AI + Fabric), this env REUSES the existing Document Intelligence + Azure OpenAI and the
# existing SQL database in Fabric (referenced by endpoint), and provisions only the hosting stack:
# ACR, Container Apps (web public+EasyAuth → internal api), Service Bus, Blob, Key Vault, identities.
#
# GUARDRAIL (spec §18): non-prod. Apply is PR-gated; no unreviewed infra deploys.

data "azurerm_client_config" "current" {}

locals {
  name_prefix = "coa-${var.environment}"
  compact     = "coa${var.environment}"
  tags = {
    project     = "customer-order-automation"
    environment = var.environment
    managed_by  = "terraform"
  }

  # Workloads that touch Service Bus + Blob + AI (web is UI-only).
  worker_principals = {
    for k, v in module.identity.principal_ids : k => v if contains(["api", "workers"], k)
  }

  worker_env = merge(
    {
      SERVICEBUS_NAMESPACE    = module.servicebus.namespace_endpoint
      INGESTION_QUEUE_NAME    = "ingestion"
      AP_INGESTION_QUEUE_NAME = "ingestion-ap"
    },
    var.ar_mailbox == "" ? {} : { MAILBOX = var.ar_mailbox },
    var.ap_mailbox == "" ? {} : { AP_MAILBOX = var.ap_mailbox },
  )

  deploy_images = var.image_tag == "" ? { web = null, api = null, workers = null } : {
    web     = "${module.acr.login_server}/coa-web:${var.image_tag}"
    api     = "${module.acr.login_server}/coa-api:${var.image_tag}"
    workers = "${module.acr.login_server}/coa-workers:${var.image_tag}"
  }

  # Non-secret coordinates shared by api + workers. AI + Fabric are the EXISTING resources (by var).
  app_coordinates = merge(
    {
      BLOB_ACCOUNT_URL       = module.blob.primary_blob_endpoint
      DOC_INTEL_ENDPOINT     = var.doc_intel_endpoint
      AI_FOUNDRY_ENDPOINT    = var.ai_foundry_endpoint
      AI_FOUNDRY_DEPLOYMENT  = var.ai_foundry_deployment
      AI_FOUNDRY_API_VERSION = var.ai_foundry_api_version
      FABRIC_SQL_SERVER      = var.fabric_sql_server
      FABRIC_SQL_DATABASE    = var.fabric_sql_database
    },
    var.lakehouse_sql_server == "" ? {} : { LAKEHOUSE_SQL_SERVER = var.lakehouse_sql_server },
    var.lakehouse_sql_database == "" ? {} : { LAKEHOUSE_DATABASE = var.lakehouse_sql_database },
    var.ai_foundry_invoice_deployment == "" ? {} : { AI_FOUNDRY_INVOICE_DEPLOYMENT = var.ai_foundry_invoice_deployment },
  )

  # GRAPH_CLIENT_STATE secret(s) live in Key Vault (set out-of-band). Only wired on the real deploy
  # (image_tag set) — on the infra-only first apply the secret does not exist yet.
  graph_secret_env = var.image_tag == "" ? {} : merge(
    { GRAPH_CLIENT_STATE = "${module.keyvault.key_vault_uri}secrets/graph-client-state" },
    var.ap_mailbox == "" ? {} : { GRAPH_CLIENT_STATE_AP = "${module.keyvault.key_vault_uri}secrets/graph-client-state-ap" },
  )

  api_internal_url = "http://ca-${local.name_prefix}-api"

  # Data-plane role grants for the app identities on the EXISTING AI accounts (cross-RG).
  ai_role_grants = {
    for pair in setproduct(keys(local.worker_principals), [
      { key = "di", scope = var.doc_intel_account_id, role = "Cognitive Services User" },
      { key = "oai", scope = var.openai_account_id, role = "Cognitive Services OpenAI User" },
      ]) : "${pair[0]}-${pair[1].key}" => {
      principal_id = local.worker_principals[pair[0]]
      scope        = pair[1].scope
      role         = pair[1].role
    }
  }
}

resource "azurerm_resource_group" "this" {
  name     = "rg-${local.name_prefix}"
  location = var.location
  tags     = local.tags
}

module "identity" {
  source              = "../../modules/identity"
  name_prefix         = local.name_prefix
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

module "monitor" {
  source              = "../../modules/monitor"
  name_prefix         = local.name_prefix
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

module "network" {
  source              = "../../modules/network"
  name_prefix         = local.name_prefix
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

module "keyvault" {
  source                     = "../../modules/keyvault"
  name                       = "kv-${local.name_prefix}-${var.name_suffix}"
  location                   = var.location
  resource_group_name        = azurerm_resource_group.this.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  secrets_user_principal_ids = module.identity.principal_ids
  tags                       = local.tags
}

module "acr" {
  source                = "../../modules/acr"
  name                  = "acr${local.compact}${var.name_suffix}"
  location              = var.location
  resource_group_name   = azurerm_resource_group.this.name
  acrpull_principal_ids = module.identity.principal_ids
  tags                  = local.tags
}

module "servicebus" {
  source                        = "../../modules/servicebus"
  name                          = "sb-${local.name_prefix}-${var.name_suffix}"
  location                      = var.location
  resource_group_name           = azurerm_resource_group.this.name
  sender_receiver_principal_ids = local.worker_principals
  tags                          = local.tags
}

module "blob" {
  source                         = "../../modules/blob"
  name                           = "st${local.compact}${var.name_suffix}"
  location                       = var.location
  resource_group_name            = azurerm_resource_group.this.name
  blob_contributor_principal_ids = local.worker_principals
  tags                           = local.tags
}

# Reuse the existing AI accounts: grant the app identities the data-plane roles (cross-RG scope).
resource "azurerm_role_assignment" "ai" {
  for_each             = local.ai_role_grants
  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = each.value.principal_id
}

module "container_apps" {
  source                         = "../../modules/container-apps"
  name_prefix                    = local.name_prefix
  location                       = var.location
  resource_group_name            = azurerm_resource_group.this.name
  log_analytics_workspace_id     = module.monitor.log_analytics_workspace_id
  infrastructure_subnet_id       = module.network.apps_subnet_id
  app_insights_connection_string = module.monitor.app_insights_connection_string

  registry_server = var.image_tag == "" ? null : module.acr.login_server

  apps = {
    # Public entry: serves the SPA + Entra Easy Auth, reverse-proxies /api to the internal API.
    web = {
      identity_id = module.identity.identity_ids["web"]
      image       = local.deploy_images.web
      target_port = 8080
      external    = true
      env         = { API_UPSTREAM = local.api_internal_url }
    }
    # Reviewer/upload/settings API — INTERNAL ingress only (trusts the forwarded Easy Auth identity).
    api = {
      identity_id = module.identity.identity_ids["api"]
      image       = local.deploy_images.api
      target_port = 8080
      external    = false
      env = merge(local.app_coordinates, {
        SERVICEBUS_NAMESPACE    = module.servicebus.namespace_endpoint
        INGESTION_QUEUE_NAME    = "ingestion"
        AP_INGESTION_QUEUE_NAME = "ingestion-ap"
        # Selects the user-assigned identity for DefaultAzureCredential (Fabric SQL / Lakehouse / AI).
        AZURE_CLIENT_ID = module.identity.client_ids["api"]
      })
      secret_env = local.graph_secret_env
    }
    # Workers run the AR + AP pipelines against the existing Fabric/AI/Lakehouse coordinates.
    workers = {
      identity_id = module.identity.identity_ids["workers"]
      image       = local.deploy_images.workers
      env         = merge(local.worker_env, local.app_coordinates, { AZURE_CLIENT_ID = module.identity.client_ids["workers"] })
    }
  }

  # Scheduled no-loss mailbox poll — the primary ingestion mechanism.
  jobs = {
    poll = {
      identity_id = module.identity.identity_ids["workers"]
      image       = local.deploy_images.workers
      cron        = "*/5 * * * *"
      command = var.image_tag == "" ? ["/bin/sh", "-c", "echo 'mailbox poll placeholder'; exit 0"] : [
        "npx", "tsx", "apps/workers/src/ingestion/poll-cli.ts"
      ]
      env = merge(local.worker_env, local.app_coordinates, { AZURE_CLIENT_ID = module.identity.client_ids["workers"] })
    }
  }

  tags = local.tags
}
