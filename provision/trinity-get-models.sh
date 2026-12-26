#!/bin/bash
# ============================================================
#  TRINITY LINUX - fetch the deferred model downloads
#  When a build runs with TRINITY_DOWNLOAD_MODELS=later, the
#  AI stack installs without its heavy weights. This fetches
#  exactly what was deferred, whenever you're ready:
#    - the Ollama model set (from /opt/trinity/models-pending.txt)
#    - the SD 1.5 checkpoint (path in /opt/trinity/checkpoint-pending.txt)
#  Safe to re-run: pulls skip what is already here.
#  (Clint's image-gen runs his own ComfyUI API workflow - the
#  stock weights are his to pull on demand, not the build's
#  to force. His call, 2026-12-26.)
# ============================================================
PENDING=/opt/trinity/models-pending.txt
if [ -f "$PENDING" ]; then
  echo "Pulling the deferred Ollama models..."
  while IFS= read -r m; do
    [ -n "$m" ] && ollama pull "$m"
  done < "$PENDING"
else
  echo "No deferred Ollama models ($PENDING not found) - nothing to pull."
fi
CKPT_PENDING=/opt/trinity/checkpoint-pending.txt
if [ -f "$CKPT_PENDING" ]; then
  CKPT=$(cat "$CKPT_PENDING")
  if [ -n "$CKPT" ] && [ ! -s "$CKPT" ]; then
    echo "Fetching the deferred SD checkpoint..."
    mkdir -p "$(dirname "$CKPT")"
    curl -fSL --retry 2 -o "$CKPT" \
      https://huggingface.co/runwayml/stable-diffusion-v1-5/resolve/main/v1-5-pruned-emaonly.safetensors
  fi
fi
echo "Model fetch complete."
