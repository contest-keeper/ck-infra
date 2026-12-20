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
  site_directory        = "tests/site"
}

run "files_and_the_script_carry_the_security_headers" {
  command = plan
  assert {
    condition = alltrue(flatten([for h in [
      "X-Content-Type-Options: nosniff",
      "X-Frame-Options: DENY",
      "Referrer-Policy: strict-origin-when-cross-origin",
      "Permissions-Policy: camera=(), microphone=(), geolocation=()",
      "Strict-Transport-Security: max-age=31536000",
      "Content-Security-Policy: frame-ancestors 'none'",
      ] : [
      # _headers covers files; the script must set the same on what it answers (the 404 page, latest.json).
      strcontains(cloudflare_workers_script.site[0].assets.config.headers, "\n  ${h}\n"),
      strcontains(cloudflare_workers_script.site[0].content, jsonencode(split(": ", h)[0])),
    ]]))
    error_message = "Every answer of the site must carry the security headers."
  }
}

run "the_site_is_uploaded_as_assets" {
  command = plan
  assert {
    condition = (
      cloudflare_workers_script.site[0].assets.directory == "tests/site" &&
      cloudflare_workers_script.site[0].assets.config.not_found_handling == "404-page" &&
      strcontains(cloudflare_workers_script.site[0].content, "env.ASSETS.fetch(request)")
    )
    error_message = "The built site must be served as static assets, with the 404 page for unknown paths."
  }
}

run "only_latest_json_reaches_storage" {
  command = plan
  assert {
    condition     = strcontains(cloudflare_workers_script.site[0].content, "/^\\/downloads\\/[a-z0-9-]+\\/latest\\.json$/.test(url.pathname)")
    error_message = "Only downloads/<folder>/latest.json may be fetched from storage: its 404 document is the old site."
  }
}

run "the_version_tag_follows_the_files" {
  command = plan
  assert {
    condition     = cloudflare_workers_script.site[0].annotations.workers_tag == sha256("index.html${filesha256("tests/site/index.html")}")
    error_message = "workers_tag must change with the site files (provider bug #7532), or a files-only deploy fails after apply."
  }
}

run "a_missing_site_is_refused" {
  command = plan
  variables {
    site_directory = "tests/nothing-here"
  }
  expect_failures = [var.site_directory]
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
