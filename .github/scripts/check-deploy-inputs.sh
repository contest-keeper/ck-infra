#!/usr/bin/env bash
# Guards of deploy.yml that need only environment variables. Fails closed before any Azure sign-in.
# Inputs (all from `env:`, never expanded into the script): ENVIRONMENT, IMAGE_TAG, HAS_SIGNING_KEY, HAS_REGISTRY_TOKEN,
# HAS_ORIGIN_CERT, TF_VAR_hub_behind_cloudflare, TF_VAR_custom_domain, TF_VAR_mail_domain, TF_VAR_cloudflare_zone_id, TF_VAR_alert_email.
set -euo pipefail

# The tag goes into the image name and into the job summary: only characters a tag can have.
if ! [[ "${IMAGE_TAG:-}" =~ ^[A-Za-z0-9._-]{1,128}$ ]]; then
  echo "image_tag must be 1 to 128 letters, digits, dots, dashes or underscores" >&2; exit 1
fi

# Every caller passes both. Where a repository lacks one (ck-infra had neither for develop), Terraform removes the
# Hub's signing key or its registry login, and the Hub cannot sign stick settings or pull its next image.
if [ "${HAS_SIGNING_KEY:-}" != true ]; then
  echo "the config_signing_key secret is empty: the calling repository needs it for ${ENVIRONMENT:-this environment}" >&2; exit 1
fi
if [ "${HAS_REGISTRY_TOKEN:-}" != true ]; then
  echo "the registry_token secret is empty: the calling repository needs GHCR_PULL_TOKEN" >&2; exit 1
fi

# Terraform only warns and leaves the Hub reachable without Cloudflare, while the owner thinks it is protected. Only an
# explicit false stops the deploy: a caller pinned to an older deploy.yml does not say.
if [ "${TF_VAR_hub_behind_cloudflare:-}" = true ] && [ "${HAS_ORIGIN_CERT:-}" = false ]; then
  echo "HUB_BEHIND_CLOUDFLARE is true but HUB_ORIGIN_CERT_PEM or HUB_ORIGIN_KEY_PEM is empty (docs/azure.md, Behind Cloudflare)" >&2; exit 1
fi

if [ "${ENVIRONMENT:-}" = production ]; then
  # A mutable or unreleased tag (sha-..., develop, latest) must not reach production.
  if ! [[ "$IMAGE_TAG" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
    echo "production runs a released version such as 0.2.0, not '${IMAGE_TAG}'" >&2; exit 1
  fi
  # ck-hub and ck-infra both deploy production. Where one of them lacks a variable, its deploy would
  # remove the domain, the mail or their DNS records.
  if [ -z "${TF_VAR_custom_domain:-}" ] || [ -z "${TF_VAR_mail_domain:-}" ] || [ -z "${TF_VAR_cloudflare_zone_id:-}" ]; then
    echo "production needs the variables HUB_DOMAIN, MAIL_DOMAIN and CLOUDFLARE_ZONE_ID in the calling repository" >&2; exit 1
  fi
  # Without an address Terraform makes no alerts (alerts.tf), and a down production Hub then mails nobody. The owner chose
  # to deploy anyway (2026-12-08), so this only warns, in the job log and as a GitHub annotation.
  if [ -z "${TF_VAR_alert_email:-}" ]; then
    echo "::warning::ALERT_EMAIL not set: production alerts are off"
  fi
fi
