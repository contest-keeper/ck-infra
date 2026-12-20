terraform {
  required_version = ">= 1.11"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.14"
    }
  }

  # Same state storage and container as infra/azure, key "subscription.tfstate". Per environment:
  #   export ARM_SUBSCRIPTION_ID=<sub> TF_DATA_DIR=.terraform-<env> TF_VAR_security_email=<address>
  #   terraform init -reconfigure -backend-config=backend.hcl && terraform apply
  backend "azurerm" {}
}

# Applied by a subscription Owner from their own `az login`, never by the deploy workflow: the deploy identity only has
# Contributor on rg-ckhub, which cannot write policy exemptions or security contacts, and it should stay that way.
provider "azurerm" {
  features {}
  resource_provider_registrations = "none"
  storage_use_azuread             = true
}
