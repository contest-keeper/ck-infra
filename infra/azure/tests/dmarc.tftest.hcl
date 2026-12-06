# Offline tests of the DMARC record: the providers are mocked, so no Azure or Cloudflare call is made.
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

override_resource {
  target = azurerm_email_communication_service_domain.mail
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000002/resourceGroups/rg-ckhub/providers/Microsoft.Communication/emailServices/ecs/domains/mail.example.org"
    verification_records = [{
      domain = [{ name = "@", type = "TXT", value = "ms-domain-verification=x", ttl = 3600 }]
      spf    = [{ name = "@", type = "TXT", value = "v=spf1 include:spf.protection.outlook.com -all", ttl = 3600 }]
      dkim   = [{ name = "selector1-azurecomm-prod-net._domainkey", type = "CNAME", value = "a.example.net", ttl = 3600 }]
      dkim2  = [{ name = "selector2-azurecomm-prod-net._domainkey", type = "CNAME", value = "b.example.net", ttl = 3600 }]
    }]
  }
}

variables {
  image              = "ghcr.io/contest-keeper/ck-hub:0.1.0"
  custom_domain      = "hub.example.org"
  mail_domain        = "mail.example.org"
  cloudflare_zone_id = "0123456789abcdef0123456789abcdef"
}

run "no_record_by_default" {
  command = plan
  assert {
    condition     = length(cloudflare_dns_record.dmarc) == 0
    error_message = "A DMARC record must be opt-in: a domain may already have one."
  }
}

run "strict_alignment_and_the_policy" {
  command = plan
  variables {
    mail_dmarc_policy = "quarantine"
  }
  assert {
    condition     = cloudflare_dns_record.dmarc[0].name == "_dmarc.mail.example.org" && cloudflare_dns_record.dmarc[0].content == "v=DMARC1; p=quarantine; adkim=s; aspf=s"
    error_message = "The record must sit at _dmarc.<mail_domain> with strict alignment."
  }
}

run "reports_go_to_the_mailbox" {
  command = plan
  variables {
    mail_dmarc_policy         = "reject"
    mail_dmarc_report_address = "dmarc@example.org"
  }
  assert {
    condition     = endswith(cloudflare_dns_record.dmarc[0].content, "; rua=mailto:dmarc@example.org")
    error_message = "The report address must be published as rua."
  }
}

run "no_record_without_mail" {
  command = plan
  variables {
    mail_domain       = ""
    mail_dmarc_policy = "reject"
  }
  assert {
    condition     = length(cloudflare_dns_record.dmarc) == 0
    error_message = "Without mail there is no domain to protect."
  }
}

run "an_unknown_policy_is_refused" {
  command = plan
  variables {
    mail_dmarc_policy = "maybe"
  }
  expect_failures = [var.mail_dmarc_policy]
}

run "a_report_list_is_refused" {
  command = plan
  variables {
    mail_dmarc_policy         = "reject"
    mail_dmarc_report_address = "a@example.org,b@example.org"
  }
  expect_failures = [var.mail_dmarc_report_address]
}

run "an_uppercase_domain_in_the_report_address_is_accepted" {
  command = plan
  variables {
    mail_dmarc_policy         = "reject"
    mail_dmarc_report_address = "dmarc@EXAMPLE.ORG"
  }
}
