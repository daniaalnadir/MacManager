#!/bin/bash
# Run interactively on the maintainer's Mac, never on a CI runner.
set -euo pipefail
set +x
repo=daniaalnadir/MacManager
if [[ ! -t 0 || $# != 1 || ! -f $1 ]]; then
  echo "Usage: ./scripts/setup-release-secrets.sh /path/to/developer-id.p12" >&2
  exit 1
fi
rules=$(gh api "repos/$repo/environments/release/deployment-branch-policies" \
  --jq '.branch_policies[] | [.type,.name] | join(":")')
if [[ "$rules" != 'tag:v*' ]]; then
  echo "Check release environment restrictions before uploading credentials." >&2
  exit 1
fi

echo "Destination: $repo (release environment)"
read -r -s -p "Developer ID Application .p12 password: " cert_password
echo
read -r -p "Apple Developer team ID: " team
read -r -p "Apple Account email: " email
read -r -s -p "Apple app-specific password: " app_password
echo
[[ -n $cert_password && $team =~ ^[A-Z0-9]{10}$ && $email == *@* && -n $app_password ]] || exit 1
# Check the certificate and password locally before updating any secrets.
subject=$(printf '%s\n' "$cert_password" |
  /usr/bin/openssl pkcs12 -in "$1" -clcerts -nokeys -passin stdin |
  /usr/bin/openssl x509 -noout -subject -checkend 0)
if [[ $subject != *"Developer ID Application:"* || $subject != *"($team)"* ]]; then
  echo "The certificate must be a Developer ID Application identity for this team." >&2
  exit 1
fi
read -r -p "Upload the signing identity and credentials to $repo? [y/N] " confirm
[[ $confirm == y || $confirm == Y ]] || exit 1
upload() {
  gh secret set "$1" --repo "$repo" --env release
}
base64 < "$1" | tr -d '\n' | upload DEVELOPER_ID_P12
printf '%s' "$cert_password" | upload DEVELOPER_ID_P12_PASSWORD
printf '%s' "$email" | upload APPLE_ID
printf '%s' "$app_password" | upload APPLE_PASSWORD
printf '%s' "$team" | upload APPLE_TEAM_ID
gh secret list --repo "$repo" --env release --json name --jq '.[].name'
