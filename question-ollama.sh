#!/bin/bash
# Query localhost llama
# Version 0.4
# dynamic fetching of models from any host. Supports thinking

# check for dependencies
if ! command -v jq &> /dev/null; then
  echo "Error: 'jq' is not installed"
  echo "To install: sudo apt install jq (Ubuntu)"
  exit 1
fi

read -p "Enter Prompt: " PROMPT

if [ -z "$PROMPT" ]; then
  echo "Error: Prompt cannot be empty."
  exit 1
fi

read -p "System prompt (Press enter for default): " SYSTEM_PROMPT

read -r -p "Enter Ollama Host (Default: http://localhost:11434): " USER_HOST
API_HOST="${USER_HOST:-http://localhost:11434}"

echo ""
echo "Fetching available models..."

# Dynamically fetch models from host
if ! TAGS_RESPONSE=$(curl -s "$API_HOST/api/tags"); then
  echo "Error: Unable to connect to Ollama at $API_HOST"
  exit 1
fi

# Parse the response for list of models
MODELS=()
while IFS= read -r line; do
  if [[ -n "$line" ]]; then
    MODELS+=("$line")
  fi
done < <(echo "$TAGS_RESPONSE" | jq -r '.models[]?.name // empty')

if [[ ${#MODELS[@]} -eq 0 ]]; then
  echo "Error: No models found. run 'ollama pull <model>' to install one."
  exit 1
fi

echo "Select a model:"
for i in "${!MODELS[@]}"; do
  echo "$((i+1))) ${MODELS[$i]}"
done

read -p $'\033[1mEnter choice: \033[0m' SELECTION

INDEX=$((SELECTION - 1))
if [[ "$SELECTION" =~ ^[0-9]+$ ]] && (( INDEX >= 0 && INDEX < ${#MODELS[@]} )); then
  MODEL="${MODELS[$INDEX]}"
else
  echo "Error: Invalid model selection."
  exit 1
fi

# Thinking
read -r -p "Enable Thinking Output? (y/n, low, medium, high) [Default: no]: " THINK_INPUT
THINK_INPUT_LOWER=$(echo "$THINK_INPUT" | tr '[:upper:]' '[:lower:]')
case "$THINK_INPUT_LOWER" in
  y|yes|t|true)
    USE_THINKING="true"
    ;;
  low|medium|high)
    USE_THINKING="\"$THINK_INPUT_LOWER\""
    ;;
  *)
    USE_THINKING="false"
    ;;
esac

read -r -p "Enter top logprobs (Enter a number, or Press Enter to disable): " LOGPROBS_INPUT

if [[ -n "$LOGPROBS_INPUT" ]]; then
  if [[ ! "$LOGPROBS_INPUT" =~ ^[0-9]+$ ]]; then
    echo "Warning: Invalid input '$LOGPROBS_INPUT'. Logprobs will be disabled."
    LOGPROBS_INPUT=""
  fi
fi

echo ""
echo $'\033[1mUsing model\033[0m:'
echo "${MODEL}"
echo ""
echo $'\033[1mResponse\033[0m:'

API_URL="$API_HOST/api/generate"

PAYLOAD=$(jq -n \
          --arg model "$MODEL" \
          --arg prompt "$PROMPT" \
          --arg system "$SYSTEM_PROMPT" \
          --argjson think "$USE_THINKING" \
          --arg logprobs "$LOGPROBS_INPUT" \
          '{model: $model, prompt: $prompt, stream: true, think: $think} + (if $system != "" then {system: $system} else {} end) + (if $logprobs !="" then {logprobs: true, top_logprobs: ($logprobs | tonumber)} else {} end)')
curl -N -s -X POST "$API_URL" -d "$PAYLOAD" | jq -j --unbuffered --argjson think_enabled "$USE_THINKING" '
  if .error then
    "\u001b[31mError from Ollama: ", .error, "\u001b[0m\n"
  elif .done then
    "\u001b[0m",
    "\n\n\u001b[1m--- Stats ---\u001b[0m\n",
    "Total Duration:      ", (.total_duration / 1000000000 | . * 100 | round / 100), "s\n",
    "Load Duration:       ", (.load_duration / 1000000 | . * 100 | round / 100), "ms\n",
    "Prompt Eval:         ", (.prompt_eval_count), " tokens (", (.prompt_eval_duration / 1000000 | . * 100 | round / 100), "ms)\n",
    "Response Eval:       ", (.eval_count), " tokens (", (.eval_duration / 1000000000 | . * 100 | round / 100), "s)\n",
    "Speed:               ", (if .eval_duration > 0 then (.eval_count / (.eval_duration / 1000000000) | . * 100 | round / 100) else 0 end), " t/s\n"
  else
    (if .thinking and $think_enabled then "\u001b[2m" + .thinking else "" end),
    if .response then
      if .logprobs then
        (.logprobs | if type=="array" then .[0] else . end) as $lp |
        "\n\u001b[1m" + (.response | tojson) + "\u001b[0m \tLP: " + ($lp.logprob | tostring) +
        (if $lp.top_logprobs then
          " \tTop: " + ([$lp.top_logprobs[] | "\(.token | tojson)(\(.logprob))"] | join(", "))
         else "" end)
      else
        "\u001b[0m" + .response
      end
    else
      ""
    end
  end
'

echo ""
