# Alerts that mail alert_email when something is wrong. The budget (budget.tf) warns about money a day late; these
# warn about the cause within minutes. Only made when alert_email is set. There is no restart alert on purpose: Azure's
# RestartCount is a lifetime counter per replica, so one old restart would keep any threshold breached; 5xx answers
# are what a crash loop looks like from outside.

locals {
  alerts = var.alert_email != ""

  # name => the Container App to watch
  watched_apps = local.alerts ? merge(
    { hub = azurerm_container_app.hub },
    var.outage_queue ? { proxy = azurerm_container_app.ingress[0] } : {},
  ) : {}

  # Apps whose minimum is 1 must always run; an app that may sleep has zero replicas by design.
  always_on_apps = {
    for k, v in local.watched_apps : k => v
    if(k == "hub" ? var.min_replicas : var.ingress_min_replicas) >= 1
  }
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

resource "azurerm_monitor_metric_alert" "no_replica" {
  for_each            = local.always_on_apps
  name                = "replicas-${each.key}-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  scopes              = [each.value.id]
  description         = "The ${each.key} has had no running replica for 5 minutes, though it is set to never sleep."
  severity            = 1
  frequency           = "PT1M"
  window_size         = "PT5M"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.App/containerApps"
    metric_name      = "Replicas"
    aggregation      = "Maximum"
    operator         = "LessThan"
    threshold        = 1
  }

  action {
    action_group_id = azurerm_monitor_action_group.alerts[0].id
  }
}

# The proxy answers 502 itself when the Hub cannot be reached (ingress.rs). The Hub's own 5xx alert never sees these.
resource "azurerm_monitor_metric_alert" "proxy_502" {
  count               = local.alerts && var.outage_queue ? 1 : 0
  name                = "proxy-502-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  scopes              = [azurerm_container_app.ingress[0].id]
  description         = "The proxy answered more than 5 requests with 502 in 5 minutes: it cannot reach the Hub."
  severity            = 1
  frequency           = "PT1M"
  window_size         = "PT5M"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.App/containerApps"
    metric_name      = "Requests"
    aggregation      = "Total"
    operator         = "GreaterThan"
    threshold        = 5

    dimension {
      name     = "statusCode"
      operator = "Include"
      values   = ["502"]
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

# With a manual 1000 RU/s (the free amount) requests past it fail with 429 instead of costing money. With autoscale
# (develop and production, up to 4000) a 429 means the database is at its maximum.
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

# Normalised RU is the busiest partition's share of its throughput, one value per minute. Its average over 5 minutes
# above 80 percent means busy for most of the window, not one spike: the warning before the 429s above start. Under
# autoscale it is measured against the maximum, so it still warns before the 429s.
resource "azurerm_monitor_metric_alert" "cosmos_busy" {
  count               = local.alerts ? 1 : 0
  name                = "cosmos-ru-${local.base}"
  resource_group_name = data.azurerm_resource_group.this.name
  scopes              = [azurerm_cosmosdb_account.this.id]
  description         = "Cosmos DB averaged more than 80 percent of its throughput over 5 minutes: it will soon refuse requests (429)."
  severity            = 3
  frequency           = "PT1M"
  window_size         = "PT5M"
  tags                = var.tags

  criteria {
    metric_namespace = "Microsoft.DocumentDB/databaseAccounts"
    metric_name      = "NormalizedRUConsumption"
    aggregation      = "Maximum"
    operator         = "GreaterThan"
    threshold        = 80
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
