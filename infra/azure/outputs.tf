output "hub_url" {
  description = "Where organizers and sticks reach the Hub. HTTPS, with Azure's own certificate. Once the proxy serves the custom domain the Hub is internal, so this is the proxy's address."
  # The deploy checks this address from outside: the Hub's own address does not answer there once it is internal.
  # Behind Cloudflare the Azure address refuses everyone but Cloudflare, the deploy's runner included.
  value = local.hub_cf ? "https://${var.custom_domain}" : var.ingress_serves_domain ? "https://${azurerm_container_app.ingress[0].ingress[0].fqdn}" : "https://${azurerm_container_app.hub.ingress[0].fqdn}"
}

output "ingress_url" {
  description = "The proxy in front of the Hub, on Azure's own address. Its status page is at /status. Empty when outage_queue is off."
  value       = local.hub_cf ? "https://${var.custom_domain}" : var.outage_queue ? "https://${azurerm_container_app.ingress[0].ingress[0].fqdn}" : ""
}

output "container_app" {
  value = azurerm_container_app.hub.name
}

output "key_vault" {
  value = azurerm_key_vault.this.name
}

output "custom_domain_verification_id" {
  description = "The value of the TXT record asuid.<hostname> that proves to Azure you own the custom domain. It goes into a public DNS record, so it is not a secret."
  value       = nonsensitive(local.front.custom_domain_verification_id)
}

output "custom_domain_target" {
  description = "What the CNAME record of the custom domain points to."
  value       = local.front.ingress[0].fqdn
}

output "mail_domain_id" {
  description = "The resource id of the mail sender domain, for checking its verification by hand. Empty without mail."
  value       = local.mail ? azurerm_email_communication_service_domain.mail[0].id : ""
}

output "image_publisher_client_id" {
  description = "Client id of the image publisher identity: the ck-os variable CK_IMAGE_PUBLISH_CLIENT_ID. Empty when image_publisher_subject is not set."
  value       = one(azurerm_user_assigned_identity.image_publisher[*].client_id)
}

output "hub_size" {
  description = "The Hub's normal size and whether contest mode owns its size. The deploy sets the size when contest mode is off, because Terraform ignores it on the app."
  value = {
    resource_group = data.azurerm_resource_group.this.name
    contest_mode   = local.contest_mode
    cpu            = var.hub_cpu
    memory         = var.hub_memory
    min_replicas   = var.min_replicas
  }
}
