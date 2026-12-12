# Production: the released site, built from main. The public hostname comes from the GitHub environment variable
# WEBSITE_DOMAIN (contestkeeper.com).
# Its own name: develop's Worker is ck-website-ckweb in the same Cloudflare account, and a shared name would let
# each environment overwrite the other's site.
name = "ckwebprod"
# Microsoft naming convention in Poland Central (owner decision, same as develop): the storage is
# stckwebprodprodplc001 (21 of 24 characters). The Worker keeps its name.
legacy_names = false
environment  = "prod"
region_code  = "plc"
# The Poland group of the Hub stack (made by bootstrap.sh with ENV_GROUP, see infra/azure/environments/production.tfvars).
resource_group_name = "rg-ckhub-prod-plc-001"
