{ pkgs, ... }:

let
  modelDir = "/var/lib/llama-models";
  # Qwen4 needs upstream llama.cpp >= b12973 (PR ggml-org/llama.cpp#33626);
  # nixpkgs pins 0.9.0/b12110 and even nixpkgs master only has 1.1.1/b12977.
  # b13009 additionally carries the qwen4exp MTP fixes (#33702, #33778):
  # without them the draft head gets the wrong hidden width, so
  # --spec-type draft-mtp drafts junk and costs more than it saves.
  # npmRoot/npmDepsHash track nixpkgs master's 1.1.1 — the ui/apps/chat
  # lock file is byte-identical at b13009. doCheck off: nixpkgs' 0.9.0
  # checkFlags predate the 1.1.x tests (test-kv-cache-scales, test-mtmd-impl).
  llama-cpp = (pkgs.llama-cpp.override { vulkanSupport = true; }).overrideAttrs (old: {
    version = "b13009";
    # nixpkgs hardcodes LLAMA_BUILD_NUMBER/COMMIT in a let binding, so without
    # this the binary reports build 12110 and /props lies about the pin.
    # The web UI bundle keeps the stale number (cosmetic, unused here).
    cmakeFlags = map (
      f:
      if f == "-DLLAMA_BUILD_NUMBER:STRING=12110" then
        "-DLLAMA_BUILD_NUMBER:STRING=13009"
      else if f == "-DLLAMA_BUILD_COMMIT:STRING=cd959ba" then
        "-DLLAMA_BUILD_COMMIT:STRING=04b24aa"
      else
        f
    ) old.cmakeFlags;
    src = pkgs.fetchFromGitHub {
      owner = "ggml-org";
      repo = "llama.cpp";
      # tag b13009 (2026-12-05)
      rev = "04b24aa534b51bb268162bf5e80bc9c81a3a5dbe";
      hash = "sha256-1Ppg05f6r9R+ax/sx6H6tvidcWpmPcaN8R2NO2oxylk=";
    };
    npmRoot = "ui/apps/chat";
    npmDepsHash = "sha256-ogXf1Ay3TnCLbkMcXVHdZhxL3PzJdlMT+RyXpcy/Qrw=";
    doCheck = false;
  });

  mkLlamaService =
    {
      model,
      # Optional speculative MTP draft (separate GGUF, e.g. dense Qwen 27B:
      # "MTP/mtp-Qwen3.8-27B-Q4_0.gguf"). Passed via -md; the unit also
      # requires the draft to exist before starting.
      draftModel ? null,
      # Extra GGUF files the model is split across (e.g. the Qwen4 engram
      # shard, which is a separate split file: the load fails without it).
      extraFiles ? [ ],
      # KV cache quant. q8_0 = default (quality, what both instances
      # historically used). q4_0/q4_1 = ~1.8× smaller KV -> less UMA
      # bandwidth per attention step, so faster decode at LONG contexts
      # (never slower; negligible difference at short contexts), at a
      # small quality cost confined to the 16 gated-attention layers on
      # this hybrid arch (the DeltaNet blocks cache no KV at all).
      cacheTypeK ? "q8_0",
      cacheTypeV ? "q8_0",
      alias ? null,
      port,
      ctxSize,
      description,
      autostart ? true,
      temperature ? null,
      topP ? null,
      topK ? null,
      minP ? null,
      presencePenalty ? null,
      reasoning ? null,
      extraFlags ? [ ],
    }:
    {
      inherit description;
      after = [ "network.target" ];
      wantedBy = if autostart then [ "multi-user.target" ] else [ ];
      serviceConfig = {
        Type = "exec";
        User = "llama";
        Group = "llama";
        ExecStart = builtins.concatStringsSep " " (
          [
            "${llama-cpp}/bin/llama-server"
            "--model"
            "${modelDir}/${model}"
          ]
          ++ (
            if draftModel != null then
              [
                "-md"
                "${modelDir}/${draftModel}"
              ]
            else
              [ ]
          )
          ++ [
            "--port"
            (toString port)
            "--host"
            "0.0.0.0"
            "--ctx-size"
            (toString ctxSize)
            "-fa"
            "on"
            "-ngl"
            "99"
            "--cache-type-k"
            cacheTypeK
            "--cache-type-v"
            cacheTypeV
            "--keep"
            "1024"
          ]
          ++ (
            if alias != null then
              [
                "--alias"
                alias
              ]
            else
              [ ]
          )
          ++ (
            if temperature != null then
              [
                "--temp"
                (toString temperature)
              ]
            else
              [ ]
          )
          ++ (
            if topP != null then
              [
                "--top-p"
                (toString topP)
              ]
            else
              [ ]
          )
          ++ (
            if topK != null then
              [
                "--top-k"
                (toString topK)
              ]
            else
              [ ]
          )
          ++ (
            if minP != null then
              [
                "--min-p"
                (toString minP)
              ]
            else
              [ ]
          )
          ++ (
            if presencePenalty != null then
              [
                "--presence-penalty"
                (toString presencePenalty)
              ]
            else
              [ ]
          )
          ++ (
            if reasoning != null then
              [
                "--reasoning"
                reasoning
              ]
            else
              [ ]
          )
          ++ extraFlags
        );
        Restart = "on-failure";
        RestartSec = "5s";
      };
      unitConfig.ConditionPathExists = [
        "${modelDir}/${model}"
      ]
      ++ (if draftModel != null then [ "${modelDir}/${draftModel}" ] else [ ])
      ++ map (f: "${modelDir}/${f}") extraFiles;
    };

  llama-download-models = pkgs.writeShellScriptBin "llama-download-models" ''
    set -euo pipefail
    HF="${pkgs.python3Packages.huggingface-hub}/bin/hf"

    # HF_HUB_ENABLE_HF_TRANSFER is deprecated in hub v2 (hf_transfer is no
    # longer used); Xet high-performance transfer is the current switch.
    run() {
      sudo -u llama env HF_XET_HIGH_PERFORMANCE=1 "$@"
    }

    # NOTE: use exact filenames per download; never glob+rename across models
    # (a previous glob-based "normalise" loop overwrote the MoE file with
    #  the 27B file, so the fast instance silently served the dense model).
    # The "UD-Q4_K_XL/*" include gets both split shards: weights+MTP and the
    # engram table, which stays on SSD and is gathered lazily at runtime.
    echo "Downloading Qwen4-35B-A3B UD-Q4_K_XL (~33.8GB: 23.0GB weights + 10.7GB engram)..."
    run $HF download unsloth/Qwen4-35B-A3B-GGUF \
      --include "UD-Q4_K_XL/*" \
      --local-dir ${modelDir}

    echo "Done! Start service:"
    echo "  sudo systemctl start llama-qwen4-35b-a3b"
  '';
in
{
  # ── Fast MoE instance (port 8001) ──────────────────────────────────
  # Unsloth instruct mode: temp 0.7, top_p 0.8, top_k 20, min_p 0.0
  # MoE = ~3B active params, MTP speculative decoding for speed.
  #
  # ON-DEMAND REASONING (no separate instance needed):
  #   Thinking is OFF by default (--reasoning off). Any request can opt in
  #   per-call via the OpenAI-compatible API:
  #     chat_template_kwargs: { "enable_thinking": true }
  #   → response includes reasoning_content (thinking tokens).
  #   NOTE: top-level "reasoning_effort" does NOT enable Qwen thinking on
  #   llama.cpp build 10408 (only makes replies verbose) — use the kwargs
  #   above. Verified empirically on this host. Remove the --reasoning off
  #   default (reasoning=null) to let the model's template decide instead.
  #
  # NO MLOCK: with -ngl 99 weights live in Vulkan device memory (UMA/GTT),
  # not the process mapping — VmLck stays 0 kB, so --load-mode mlock is a
  # no-op on this build and was removed (verified empirically).
  systemd.services.llama-qwen4-35b-a3b = mkLlamaService {
    # Split GGUF: 00001 = MoE weights + embedded MTP head, 00002 = engram
    # (PLE n-gram table). llama.cpp finds the shard sibling on its own; the
    # unit only needs both paths to exist.
    model = "UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf";
    extraFiles = [ "UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf" ];
    alias = "qwen4-35b-a3b";
    port = 8001;
    # Native 1M. Kept at the 128K that measured as the pp-speed sweet spot on
    # the previous arch: Qwen4 caches KV for only its ~10 full-attention layers
    # of 41 (~5 KB/token at q8_0), so more context costs prompt processing
    # only, not memory. Raise to 262144 once pp throughput is measured.
    ctxSize = 131072;
    # Unsloth non-thinking defaults. llama-server has a single global sampler
    # set; a request that opts into thinking should override temp/top_p/min_p
    # (and presence_penalty) in the API call.
    temperature = 0.7;
    topP = 0.8;
    topK = 20;
    minP = 0.0;
    presencePenalty = 1.5;
    reasoning = "off";
    # KV cache left at the q8_0 default: q4_0 KV is unproven on the Qwen4
    # hybrid + QSA-indexer memory (the old delta-net instance could use it).
    extraFlags = [
      "--spec-type"
      "draft-mtp"
      "--spec-draft-n-max"
      "2"
      # A new client session sends the same ~25K system prompt as the last one
      # but a different header (session id), so the cached prefix diverges in
      # the first few tokens and the whole prompt is re-prefilled (~26 s at 975
      # t/s). KV shifting reuses the still-identical chunks instead. Revert to
      # the default (0, off) if this turns out to cost more than it saves.
      "--cache-reuse"
      "256"
      # Engram: mmap + lazy gather keeps the 10.7GB table off the GTT budget
      # (62GB, shared with the display); -ot pins it to host RAM instead of
      # letting the loader place it on the device.
      "--load-mode"
      "mmap"
      "--lazy-mode"
      "on"
      "-ot"
      "per_layer_token_embd=CPU"
      "--ubatch-size"
      "2048"
      "--poll"
      "100"
    ];
    description = "llama.cpp - Qwen4-35B-A3B (MoE, fast)";
  };

  users.users.llama = {
    isSystemUser = true;
    group = "llama";
    home = modelDir;
  };
  users.groups.llama = { };
  users.users.edgar.extraGroups = [ "llama" ];
  systemd.tmpfiles.rules = [ "d ${modelDir} 0775 llama llama -" ];

  environment.systemPackages = [
    llama-cpp
    llama-download-models
    pkgs.python3Packages.hf-transfer
  ];
}
