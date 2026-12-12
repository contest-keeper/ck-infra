# Offline tests of the variable validations: the providers are mocked, so no Azure or Cloudflare call is made.
# Run with `terraform test` after `terraform init -backend=false`.
mock_provider "azurerm" {
  # The mock fills strings with random text; these have to look real or the provider's own checks fail.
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

run "defaults_are_accepted" {
  command = plan
}

run "develop_values_are_accepted" {
  command = plan
  variables {
    custom_domain           = "hub.dev.contestkeeper.com"
    mail_domain             = "mail.dev.contestkeeper.com"
    cloudflare_zone_id      = "0123456789abcdef0123456789abcdef"
    image_publisher_subject = "repo:contest-keeper@123/ck-os@456:environment:develop"
    hub_cpu                 = 0.25
    hub_memory              = "0.5Gi"
    budget_start_date       = "2026-12-01T00:00:00Z"
    monthly_budget          = 5
  }
}

run "the_bare_domain_is_refused_for_the_hub" {
  command = plan
  variables {
    custom_domain = "contestkeeper.com"
  }
  expect_failures = [var.custom_domain]
}

run "the_root_domain_is_refused_for_mail" {
  command = plan
  variables {
    mail_domain = "contestkeeper.com"
  }
  expect_failures = [var.mail_domain]
}

run "mail_and_hub_must_differ" {
  command = plan
  variables {
    custom_domain = "hub.contestkeeper.com"
    mail_domain   = "hub.contestkeeper.com"
  }
  expect_failures = [var.mail_domain]
}

run "a_publisher_subject_of_another_repository_is_refused" {
  command = plan
  variables {
    image_publisher_subject = "repo:someone/else:environment:production"
  }
  expect_failures = [var.image_publisher_subject]
}

run "a_publisher_subject_with_a_wildcard_branch_is_refused" {
  command = plan
  variables {
    image_publisher_subject = "repo:contest-keeper/ck-os:ref:refs/heads/*"
  }
  expect_failures = [var.image_publisher_subject]
}

run "memory_must_be_twice_the_cpu" {
  command = plan
  variables {
    hub_cpu    = 0.5
    hub_memory = "0.5Gi"
  }
  expect_failures = [var.hub_memory]
}

run "proxy_memory_must_be_twice_the_cpu" {
  command = plan
  variables {
    ingress_memory = "4Gi"
  }
  expect_failures = [var.ingress_memory]
}

run "a_negative_budget_is_refused" {
  command = plan
  variables {
    monthly_budget = -1
  }
  expect_failures = [var.monthly_budget]
}

run "a_budget_start_inside_a_month_is_refused" {
  command = plan
  variables {
    budget_start_date = "2026-12-15T00:00:00Z"
  }
  expect_failures = [var.budget_start_date]
}

run "the_proxy_cpu_must_be_a_container_apps_step" {
  command = plan
  variables {
    ingress_cpu    = 0.3
    ingress_memory = "0.6Gi"
  }
  expect_failures = [var.ingress_cpu]
}

run "hub_probes_split_liveness_and_readiness" {
  command = plan

  assert {
    condition     = azurerm_container_app.hub.template[0].container[0].readiness_probe[0].path == "/healthz" && azurerm_container_app.hub.template[0].container[0].liveness_probe[0].path == "/"
    error_message = "Readiness must use /healthz (checks the database); liveness must stay on / so a database outage never restarts the Hub."
  }
}

run "cosmos_autoscale_max_must_be_whole_thousands" {
  command = plan
  variables {
    cosmos_autoscale_max_throughput = 4500
  }
  expect_failures = [var.cosmos_autoscale_max_throughput]
}

run "cosmos_autoscale_max_must_be_at_least_1000" {
  command = plan
  variables {
    cosmos_autoscale_max_throughput = 0
  }
  expect_failures = [var.cosmos_autoscale_max_throughput]
}
