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
