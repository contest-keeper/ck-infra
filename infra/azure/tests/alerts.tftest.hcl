# Offline tests of the alerts: the providers are mocked, so no Azure call is made.
mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id       = "00000000-0000-0000-0000-000000000001"
      subscription_id = "00000000-0000-0000-0000-000000000002"
      object_id       = "00000000-0000-0000-0000-000000000003"
    }
  }
  mock_data "azurerm_resource_group" {
    defaults = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub"
      location = "germanywestcentral"
    }
  }
}
mock_provider "cloudflare" {}
mock_provider "random" {}
mock_provider "time" {}

variables {
  image = "ghcr.io/contest-keeper/ck-hub:0.1.0"
}

run "no_alerts_by_default" {
  command = plan
  assert {
    condition     = length(azurerm_monitor_action_group.alerts) == 0 && length(azurerm_monitor_metric_alert.errors) == 0 && length(azurerm_monitor_metric_alert.cosmos_throttled) == 0 && length(azurerm_monitor_metric_alert.cosmos_busy) == 0
    error_message = "Alerts are opt-in: they need a mailbox."
  }
}

run "the_hub_alone_without_the_queue" {
  command = plan
  variables {
    alert_email = "ops@example.org"
  }
  assert {
    condition     = length(azurerm_monitor_action_group.alerts) == 1 && length(azurerm_monitor_metric_alert.errors) == 1 && length(azurerm_monitor_metric_alert.dead_letters) == 0
    error_message = "One Hub, no proxy and no queue alerts without the queue."
  }
  assert {
    condition     = length(azurerm_monitor_metric_alert.cosmos_throttled) == 1 && length(azurerm_monitor_metric_alert.cosmos_busy) == 1 && length(azurerm_monitor_metric_alert.egress) == 1
    error_message = "The database and the storage are always watched."
  }
}

run "the_proxy_and_the_queue_are_watched_when_they_exist" {
  command = plan
  variables {
    alert_email  = "ops@example.org"
    outage_queue = true
  }
  assert {
    condition     = length(azurerm_monitor_metric_alert.errors) == 2 && length(azurerm_monitor_metric_alert.dead_letters) == 1 && length(azurerm_monitor_metric_alert.backlog) == 1
    error_message = "The proxy errors, and the queue dead letters and backlog, must be watched."
  }
}

run "a_sleeping_app_gets_no_replica_alert" {
  command = plan
  variables {
    alert_email          = "ops@example.org"
    outage_queue         = true
    min_replicas         = 1
    ingress_min_replicas = 0
  }
  assert {
    condition     = length(azurerm_monitor_metric_alert.no_replica) == 1 && contains(keys(azurerm_monitor_metric_alert.no_replica), "hub")
    error_message = "Only an app that never sleeps is watched for a missing replica."
  }
}

run "no_proxy_means_no_502_alert" {
  command = plan
  variables {
    alert_email = "ops@example.org"
  }
  assert {
    condition     = length(azurerm_monitor_metric_alert.proxy_502) == 0
    error_message = "Without the proxy there is no 502 to watch."
  }
}

run "the_egress_threshold_is_in_bytes" {
  command = plan
  variables {
    alert_email              = "ops@example.org"
    alert_egress_gb_per_hour = 3
  }
  assert {
    condition     = one(azurerm_monitor_metric_alert.egress[0].criteria).threshold == 3 * 1073741824
    error_message = "The threshold is given in GB and compared in bytes."
  }
}

run "a_list_of_addresses_is_refused" {
  command = plan
  variables {
    alert_email = "a@example.org,b@example.org"
  }
  expect_failures = [var.alert_email]
}

run "uppercase_alert_address_is_accepted" {
  command = plan
  variables {
    alert_email = "Ops@Example.ORG"
  }
  assert {
    condition     = length(azurerm_monitor_action_group.alerts) == 1
    error_message = "Mixed-case alert email addresses must be accepted."
  }
}

run "a_zero_egress_limit_is_refused" {
  command = plan
  variables {
    alert_egress_gb_per_hour = 0
  }
  expect_failures = [var.alert_egress_gb_per_hour]
}

# Production's shape (proxy and queue on, address set) must make every alert in alerts.tf. A new alert that is
# left out here would be off in production without anyone noticing.
run "production_with_an_address_makes_every_alert" {
  command = plan
  variables {
    alert_email           = "ops@example.org"
    outage_queue          = true
    ingress_serves_domain = true
    environment           = "prod"
    min_replicas          = 1
    ingress_min_replicas  = 1
  }
  assert {
    condition     = length(azurerm_monitor_action_group.alerts) == 1 && length(azurerm_monitor_metric_alert.errors) == 2
    error_message = "Production needs the action group and the 5xx alerts of the Hub and the proxy."
  }
  assert {
    condition = alltrue([
      length(azurerm_monitor_metric_alert.dead_letters) == 1,
      length(azurerm_monitor_metric_alert.backlog) == 1,
      length(azurerm_monitor_metric_alert.cosmos_throttled) == 1,
      length(azurerm_monitor_metric_alert.egress) == 1,
      length(azurerm_monitor_metric_alert.no_replica) == 2,
      length(azurerm_monitor_metric_alert.proxy_502) == 1,
    ])
    error_message = "Production needs the dead-letter, backlog, Cosmos 429, egress, replica and proxy 502 alerts."
  }
}

# The owner deploys production without an alert address (2026-12-08): that must plan cleanly and make no alert
# resource, not fail. The deploy only warns (check-deploy-inputs.sh).
run "production_without_an_address_plans_cleanly_with_no_alerts" {
  command = plan
  variables {
    alert_email           = ""
    outage_queue          = true
    ingress_serves_domain = true
    environment           = "prod"
    min_replicas          = 1
    ingress_min_replicas  = 1
  }
  assert {
    condition = alltrue([
      length(azurerm_monitor_action_group.alerts) == 0,
      length(azurerm_monitor_metric_alert.errors) == 0,
      length(azurerm_monitor_metric_alert.dead_letters) == 0,
      length(azurerm_monitor_metric_alert.backlog) == 0,
      length(azurerm_monitor_metric_alert.cosmos_throttled) == 0,
      length(azurerm_monitor_metric_alert.cosmos_busy) == 0,
      length(azurerm_monitor_metric_alert.egress) == 0,
      length(azurerm_monitor_metric_alert.no_replica) == 0,
      length(azurerm_monitor_metric_alert.proxy_502) == 0,
    ])
    error_message = "Without an alert address production makes no alert resource."
  }
}
