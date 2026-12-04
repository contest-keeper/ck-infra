# Production: the released site, built from main. The public hostname comes from the GitHub environment variable
# WEBSITE_DOMAIN (contestkeeper.com).
# Its own name: develop's Worker is ck-website-ckweb in the same Cloudflare account, and a shared name would let
# each environment overwrite the other's site.
name = "ckwebprod"
