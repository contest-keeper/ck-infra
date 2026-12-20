output "public_url" {
  description = "The public address of the site, or the storage address without a public name (which then serves no site)."
  value       = local.proxy_site ? "https://${var.public_hostname}/" : azurerm_storage_account.site.primary_web_endpoint
}
