#!/usr/bin/env bash
set -euo pipefail

: "${AWS_REGION:?Définir AWS_REGION pour Amazon Bedrock.}"
: "${AWS_BEARER_TOKEN_BEDROCK:?Définir AWS_BEARER_TOKEN_BEDROCK avec une clé API Bedrock.}"

if [[ ! $AWS_REGION =~ ^[a-z]{2}(-[a-z0-9]+)+-[0-9]+$ ]]; then
  printf '%s\n' 'Région AWS invalide.' >&2
  exit 2
fi

for arg in "$@"; do
  if [[ $arg == --model || $arg == --model=* ]]; then
    printf '%s\n' 'Le modèle Coherence est fixé à Amazon Ergo 1.0.' >&2
    exit 2
  fi
done

export OPENAI_BASE_URL="https://bedrock-runtime.${AWS_REGION}.amazonaws.com/openai/v1"
export OPENAI_API_KEY="$AWS_BEARER_TOKEN_BEDROCK"
export OPENAI_MODEL="global.amazon.ergo-1.0"
unset OPENAI_ORG_ID OPENAI_PROJECT_ID

exec coherence "$@"
