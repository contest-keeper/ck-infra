# Alerts that mail alert_email when something is wrong. The budget (budget.tf) warns about money a day late; these
# warn about the cause within minutes. Only made when alert_email is set. The Hub and the proxy are single copies, so
# one restart is already news.

locals {
  alerts = var.alert_email != ""

  # name => the Container App to watch
  watched_apps = local.alerts ? merge(
    { hub = azurerm_container_app.hub },
    var.outage_queue ? { proxy = azurerm_container_app.ingress[0] } : {},
  ) : {}
}

resource "azurerm_monitor_action_group" "alerts" {
  count               = local.alerts ? 1 : 0
  name                = "ag-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  short_name          = "ckalert"
  tags                = var.tags

  email_receiver {
    name                    = "owner"
    email_address           = var.alert_email
    use_common_alert_schema = true
  }
}

resource "azurerm_monitor_metric_alert" "restarts" {
  for_each            = local.watched_apps
  name                = "restarts-${each.key}-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  scopes              = [each.value.id]
  description         = "The ${each.key} restarted: a crash, a failed probe or a flood. It runs as one copy, so every restart is a gap."
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.App/containerApps"
    metric_name      = "RestartCount"
    aggregation      = "Total"
    operator         = "GreaterThan"
    threshold        = 1
  }

  action {
    action_group_id = azurerm_monitor_action_group.alerts[0].id
  }
}

resource "azurerm_monitor_metric_alert" "errors" {
  for_each            = local.watched_apps
  name                = "errors-${each.key}-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  scopes              = [each.value.id]
  description         = "The ${each.key} answered more than 20 requests with a 5xx in 15 minutes."
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.App/containerApps"
    metric_name      = "Requests"
    aggregation      = "Total"
    operator         = "GreaterThan"
    threshold        = 20

    dimension {
      name     = "statusCodeCategory"
      operator = "Include"
      values   = ["5xx"]
    }
  }

  action {
    action_group_id = azurerm_monitor_action_group.alerts[0].id
  }
}

# The queue only matters when outage_queue is on. Dead letters are messages nothing reads again.
resource "azurerm_monitor_metric_alert" "dead_letters" {
  count               = local.alerts && var.outage_queue ? 1 : 0
  name                = "deadletters-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  scopes              = [azurerm_servicebus_namespace.this[0].id]
  description         = "The queue holds dead-lettered messages: reports the Hub never took. Nothing reads them again."
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.ServiceBus/namespaces"
    metric_name      = "DeadletteredMessages"
    aggregation      = "Maximum"
    operator         = "GreaterThan"
    threshold        = 0
  }

  action {
    action_group_id = azurerm_monitor_action_group.alerts[0].id
  }
}

resource "azurerm_monitor_metric_alert" "backlog" {
  count               = local.alerts && var.outage_queue ? 1 : 0
  name                = "backlog-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  scopes              = [azurerm_servicebus_namespace.this[0].id]
  description         = "More than 1000 messages wait in the queue: the Hub is down or not taking them, or the proxy is being flooded."
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.ServiceBus/namespaces"
    metric_name      = "ActiveMessages"
    aggregation      = "Maximum"
    operator         = "GreaterThan"
    threshold        = 1000
  }

  action {
    action_group_id = azurerm_monitor_action_group.alerts[0].id
  }
}

# The database has a fixed 1000 RU/s (free tier): beyond it requests fail with 429 instead of costing money.
resource "azurerm_monitor_metric_alert" "cosmos_throttled" {
  count               = local.alerts ? 1 : 0
  name                = "cosmos-429-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  scopes              = [azurerm_cosmosdb_account.this.id]
  description         = "Cosmos DB refused more than 100 requests in 15 minutes (429): the database is at its throughput limit."
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT15M"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.DocumentDB/databaseAccounts"
    metric_name      = "TotalRequests"
    aggregation      = "Count"
    operator         = "GreaterThan"
    threshold        = 100

    dimension {
      name     = "StatusCode"
      operator = "Include"
      values   = ["429"]
    }
  }

  action {
    action_group_id = azurerm_monitor_action_group.alerts[0].id
  }
}

resource "azurerm_monitor_metric_alert" "egress" {
  count               = local.alerts ? 1 : 0
  name                = "egress-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  scopes              = [azurerm_storage_account.downloads.id]
  description         = "More than ${var.alert_egress_gb_per_hour} GB left the downloads account within an hour: someone is pulling the installers in bulk."
  severity            = 2
  frequency           = "PT15M"
  window_size         = "PT1H"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.Storage/storageAccounts"
    metric_name      = "Egress"
    aggregation      = "Total"
    operator         = "GreaterThan"
    threshold        = var.alert_egress_gb_per_hour * 1073741824
  }

  action {
    action_group_id = azurerm_monitor_action_group.alerts[0].id
  }
}
