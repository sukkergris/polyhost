#!/usr/bin/env bash
set -u

source "$(dirname -- "${BASH_SOURCE[0]}")/../../lib-bash/header.sh"

source "${PROJECT_ROOT}/backup/habibi-vip-taxi/backup.env"

dotnet tool run sq -- config add "$HVT_SQ_APP" "$HVT_SQ_CLIENT_ID" "$HVT_SQ_CLIENT_SECRET" -u "$HVT_SQ_URL" --use

dotnet sq config use "$HVT_SQ_APP"

dotnet sq sync out "${PROJECT_ROOT}/backup/habibi-vip-taxi/backup" --describe
