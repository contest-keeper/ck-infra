# Offline tests of the website Worker: the providers are mocked, so no Azure or Cloudflare call is made.
mock_provider "azurerm" {
  mock_data "azurerm_resource_group" {
    defaults = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub"
      location = "germanywestcentral"
    }
  }
}
mock_provider "cloudflare" {}
mock_provider "random" {}

# The Worker text names the storage host, which Azure only knows after apply.
override_resource {
  target          = azurerm_storage_account.site
  override_during = plan
  values = {
    id               = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub/providers/Microsoft.Storage/storageAccounts/ckwebabcde"
    primary_web_host = "ckwebabcde.z6.web.core.windows.net"
  }
}

variables {
  public_hostname       = "dev.example.org"
  cloudflare_zone_id    = "0123456789abcdef0123456789abcdef"
  cloudflare_account_id = "0123456789abcdef0123456789abcdef"
}

run "the_worker_sets_the_security_headers" {
  command = plan
  assert {
    condition = alltrue([
      strcontains(cloudflare_workers_script.site[0].content, "\"X-Content-Type-Options\", \"nosniff\""),
      strcontains(cloudflare_workers_script.site[0].content, "\"X-Frame-Options\", \"DENY\""),
      strcontains(cloudflare_workers_script.site[0].content, "\"Referrer-Policy\", \"strict-origin-when-cross-origin\""),
      strcontains(cloudflare_workers_script.site[0].content, "\"Permissions-Policy\", \"camera=(), microphone=(), geolocation=()\""),
      strcontains(cloudflare_workers_script.site[0].content, "Strict-Transport-Security"),
    ])
    error_message = "The Worker must add the security headers: storage cannot."
  }
}

run "the_worker_still_redirects_plain_http" {
  command = plan
  assert {
    condition     = strcontains(cloudflare_workers_script.site[0].content, "Response.redirect(url.toString(), 301)")
    error_message = "Plain HTTP must be redirected to HTTPS."
  }
}

run "no_worker_without_a_public_name" {
  command = plan
  variables {
    public_hostname = ""
  }
  assert {
    condition     = length(cloudflare_workers_script.site) == 0
    error_message = "Without a public name nothing is made in Cloudflare."
  }
}

run "microsoft_names_put_environment_and_region_in_the_storage_name" {
  command = plan

  variables {
    environment = "dev"
    region_code = "plc"
  }

  assert {
    condition     = azurerm_storage_account.site.name == "stckwebdevplc001"
    error_message = "The develop storage must be named stckwebdevplc001."
  }
}

run "legacy_names_keep_the_suffixed_storage_name" {
  command = plan

  # The random suffix is only known after apply: pin it for the plan.
  override_resource {
    target          = random_string.suffix
    override_during = plan
    values = {
      result = "abcde"
    }
  }

  variables {
    legacy_names = true
  }

  assert {
    condition     = azurerm_storage_account.site.name == "ckwebabcde"
    error_message = "Legacy names are the name plus a five-character suffix."
  }
}

run "a_storage_name_over_24_characters_is_refused" {
  command = plan

  variables {
    name        = "abcdefghijklmn"
    environment = "prod"
    region_code = "abcd"
  }

  expect_failures = [azurerm_storage_account.site]
}

run "production_names_carry_prod_once" {
  command = plan

  variables {
    name        = "ckwebprod"
    environment = "prod"
    region_code = "plc"
  }

  assert {
    condition     = azurerm_storage_account.site.name == "stckwebprodplc001"
    error_message = "The production storage must be named stckwebprodplc001."
  }
}
