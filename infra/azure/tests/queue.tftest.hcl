# Offline tests of the ingress queue: the providers are mocked, so no Azure call is made.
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
  image        = "ghcr.io/contest-keeper/ck-hub:0.1.0"
  outage_queue = true
  alert_email  = "ops@example.org"
}

# What sticks send while the Hub is down waits in this queue. A message that is dropped without a trace is a lost
# recording of a contest, so every way out of the queue except the Hub taking it must leave a dead letter, and the
# dead-letter alert must fire on the first one.
run "a_message_that_expires_is_dead_lettered_not_dropped" {
  command = plan
  assert {
    condition     = azurerm_servicebus_queue.reports[0].dead_lettering_on_message_expiration == true
    error_message = "Without dead-lettering on expiry a message past its TTL vanishes and the dead-letter alert never fires."
  }
  assert {
    condition     = azurerm_servicebus_queue.reports[0].default_message_ttl == "P14D" && azurerm_servicebus_queue.reports[0].max_delivery_count >= 1000
    error_message = "The queue keeps a message 14 days and delivers it many times before it is set aside."
  }
}

run "the_first_dead_letter_raises_the_alert" {
  command = plan
  assert {
    condition     = one(azurerm_monitor_metric_alert.dead_letters[0].criteria).metric_name == "DeadletteredMessages" && one(azurerm_monitor_metric_alert.dead_letters[0].criteria).threshold == 0 && one(azurerm_monitor_metric_alert.dead_letters[0].criteria).operator == "GreaterThan"
    error_message = "One dead-lettered message must be enough to mail the alert address."
  }
}

run "the_hub_gets_the_queue_resource_id_when_the_queue_is_enabled" {
  command = plan

  override_resource {
    target          = azurerm_servicebus_queue.reports[0]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub/providers/Microsoft.ServiceBus/namespaces/ckhub/queues/reports"
    }
  }

  assert {
    condition     = one([for env in azurerm_container_app.hub.template[0].container[0].env : env.value if env.name == "CK_QUEUE_RESOURCE_ID"]) == "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub/providers/Microsoft.ServiceBus/namespaces/ckhub/queues/reports"
    error_message = "The Hub needs the queue resource ID to read its active and dead-letter counts."
  }
}

run "the_hub_has_no_queue_resource_id_when_the_queue_is_disabled" {
  command = plan

  variables {
    outage_queue = false
  }

  assert {
    condition     = !contains([for env in azurerm_container_app.hub.template[0].container[0].env : env.name], "CK_QUEUE_RESOURCE_ID")
    error_message = "CK_QUEUE_RESOURCE_ID must be absent when the queue is disabled."
  }
}
