#!/usr/bin/env bash
set -euo pipefail

: "${AWS_REGION:?Définir AWS_REGION pour Amazon Bedrock.}"
: "${BEDROCK_MODEL_ID:?Définir BEDROCK_MODEL_ID pour API Responses Bedrock.}"
: "${AWS_BEARER_TOKEN_BEDROCK:?Définir AWS_BEARER_TOKEN_BEDROCK avec une clé API Bedrock.}"

if [[ ! $AWS_REGION =~ ^[a-z]{2}(-[a-z0-9]+)+-[0-9]+$ ]]; then
  printf '%s\n' 'Région AWS invalide.' >&2
  exit 2
fi

export OPENAI_BASE_URL="https://bedrock-runtime.${AWS_REGION}.amazonaws.com/openai/v1"
export OPENAI_API_KEY="$AWS_BEARER_TOKEN_BEDROCK"
export OPENAI_MODEL="$BEDROCK_MODEL_ID"
unset OPENAI_ORG_ID OPENAI_PROJECT_ID

exec coherence "$@"
