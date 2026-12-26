{ ... }: {
  flake.modules.nixos.llama-cpp =
    { config, lib, pkgs, hostname, ... }:

    with lib;

    let
      cfg = config.services.llama-cpp;
      tuneCfg = config.hardware.cpu.tune;
      effectiveCpu = if tuneCfg.cpu != null then tuneCfg.cpu else tuneCfg.group;

      backendFlags = {
        none = { };
        cuda = { cudaSupport = true; };
        rocm = { rocmSupport = true; };
        vulkan = { vulkanSupport = true; };
      };

      # Strip HuggingFace `.gguf_file` suffixes (used by Unsloth's Mainline_Support
      # folder so tools don't mix layouts) down to `.gguf` on disk.
      ggufNameOf = url: removeSuffix "_file" (baseNameOf url);

      modelFile = "${cfg.modelsDir}/${ggufNameOf cfg.modelUrl}";
      mmprojFile = optionalString (cfg.mmprojUrl != null) "${cfg.modelsDir}/${ggufNameOf cfg.mmprojUrl}";
      loraFile = optionalString (cfg.loraUrl != null) "${cfg.modelsDir}/${ggufNameOf cfg.loraUrl}";
      draftFile = optionalString (cfg.draftModelUrl != null) "${cfg.modelsDir}/${ggufNameOf cfg.draftModelUrl}";

      effectiveAlias = if cfg.alias != null then cfg.alias else "qwen3.5-9b-heretic-${hostname}";

      # CPU builds pull from pkgs.cpuTune.unstable (exact -march + local ccache).
      # GPU/CUDA builds use local ccache for both host C/C++ (via
      # `mkCcacheStdenvUnstable`) and CUDA `.cu` kernels (`ccacheCudaLauncher`),
      # with `requiredSystemFeatures = [ "big-parallel" ]` keeping builds on the
      # fast tier (butthead/tungsten/hierro).
      useCudaCcache =
        cfg.gpuBackend == "cuda"
        && pkgs.stdenv.buildPlatform == pkgs.stdenv.hostPlatform
        && pkgs.stdenv.hostPlatform.isx86_64
        && (pkgs.unstable.cudaPackages.backendStdenv.cc.isGNU or false);

      cudaCcacheStdenv = pkgs.mkCcacheStdenvUnstable pkgs.unstable.cudaPackages.backendStdenv;

      ccacheCudaLauncher = pkgs.writeShellScript "ccache-cuda-launcher" ''
        if [ -d /var/cache/ccache ] && [ -w /var/cache/ccache ]; then
          export CCACHE_DIR="/var/cache/ccache"
          export CCACHE_UMASK="002"
          export CCACHE_BASEDIR="/build"
          export CCACHE_NOHASHDIR="1"
          export CCACHE_SLOPPINESS="include_file_mtime,include_file_ctime,random_seed"
          export CCACHE_COMPILERCHECK="string:${pkgs.unstable.cudaPackages.cuda_nvcc.outPath}:${pkgs.unstable.cudaPackages.backendStdenv.cc.cc.outPath}"
          export CCACHE_MAXSIZE="20G"
          export CCACHE_COMPRESS="1"
          exec "${pkgs.ccache}/bin/ccache" "$@"
        fi
        exec "$@"
      '';

      llamaPackage =
        if cfg.gpuBackend == "none" then
          pkgs.cpuTune.unstable.llama-cpp.override {
            cpuArchDynamicDispatch = false;
          }
        else
          let
            gpuBase = pkgs.unstable.llama-cpp.override (
              { cpuArchDynamicDispatch = false; }
              // backendFlags.${cfg.gpuBackend}
              // optionalAttrs useCudaCcache {
                cudaPackages = pkgs.unstable.cudaPackages // {
                  backendStdenv = cudaCcacheStdenv;
                };
              }
            );
          in
          gpuBase.overrideAttrs (old:
            let
              hasEnv = old ? env;
              oldC =
                if hasEnv && (old.env ? NIX_CFLAGS_COMPILE) then toString old.env.NIX_CFLAGS_COMPILE
                else if old ? NIX_CFLAGS_COMPILE then toString old.NIX_CFLAGS_COMPILE
                else "";
              newC =
                if effectiveCpu != null
                then lib.trim "${oldC} -march=${effectiveCpu}"
                else oldC;
              envAttrs =
                if effectiveCpu == null then { }
                else if hasEnv then { env = old.env // { NIX_CFLAGS_COMPILE = newC; }; }
                else { NIX_CFLAGS_COMPILE = newC; };
              baseCmake =
                if cfg.gpuBackend == "cuda" && cfg.cudaArch != null
                then filter (f: !(hasInfix "CMAKE_CUDA_ARCHITECTURES" f)) (old.cmakeFlags or [ ])
                  ++ [ (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" cfg.cudaArch) ]
                else (old.cmakeFlags or [ ]);
            in
            envAttrs
            // {
              cmakeFlags = baseCmake
                ++ optional useCudaCcache "-DCMAKE_CUDA_COMPILER_LAUNCHER=${ccacheCudaLauncher}"
                ++ [
                  "-DCMAKE_JOB_POOLS:STRING=link=2"
                  "-DCMAKE_JOB_POOL_LINK:STRING=link"
                ];
            }
            // optionalAttrs useCudaCcache {
              requiredSystemFeatures = (old.requiredSystemFeatures or [ ]) ++ [ "big-parallel" ];
            }
          );

      fetchItems =
        [ { url = cfg.modelUrl; dest = modelFile; } ]
        ++ optional (cfg.mmprojUrl != null) { url = cfg.mmprojUrl; dest = mmprojFile; }
        ++ optional (cfg.loraUrl != null) { url = cfg.loraUrl; dest = loraFile; }
        ++ optional (cfg.draftModelUrl != null) { url = cfg.draftModelUrl; dest = draftFile; };

      serverArgs =
        [
          "${llamaPackage}/bin/llama-server"
          "--model" modelFile
          "--alias" effectiveAlias
          "--host" "0.0.0.0"
          "--port" (toString cfg.port)
          "--parallel" (toString cfg.parallel)
          "--ctx-size" (toString cfg.ctxSize)
          "-ctk" cfg.cacheTypeK
          "-ctv" cfg.cacheTypeV
          "--jinja"
          "-fa" "on"
          "--temp" cfg.temp
          "--top-p" cfg.topP
          "--top-k" cfg.topK
          "--min-p" cfg.minP
        ]
        ++ optionals (cfg.threads != null) [
          "--threads" (toString cfg.threads)
          "--threads-batch" (toString (if cfg.threadsBatch != null then cfg.threadsBatch else cfg.threads))
        ]
        ++ optionals (cfg.mmprojUrl != null) [
          "--mmproj" mmprojFile
        ]
        ++ optionals (cfg.loraUrl != null) [
          "--lora-scaled" "${loraFile}:${cfg.loraScale}"
        ]
        ++ optionals (cfg.draftModelUrl != null) (
          [ "--model-draft" draftFile ]
          ++ optionals (cfg.specType != null) [ "--spec-type" cfg.specType ]
          ++ optionals (cfg.specDraftMax != null) [ "--spec-draft-n-max" (toString cfg.specDraftMax) ]
          ++ optionals cfg.specProbabilistic [ "--spec-draft-sampling" "probabilistic" ]
        )
        ++ optionals (cfg.gpuBackend != "none") (
          optionals cfg.fit [ "--fit" "on" "--fit-target" (toString cfg.fitTargetMiB) ]
          ++ optionals (!cfg.fit) [ "--fit" "off" ]
          # Note: leave nGpuLayers = null and tensorOverrides = [ ] when fit = true!
          # Passing explicit -ngl or -ot aborts common_params_fit_impl, which
          # otherwise places 100% of dense attention/KV in dedicated GDDR6 VRAM,
          # spills excess MoE expert tensors to system RAM, and promotes as many
          # MoE layers into physical VRAM as fit within fitTargetMiB.
          ++ optionals (cfg.nGpuLayers != null) [ "-ngl" (toString cfg.nGpuLayers) ]
          ++ concatMap (ov: [ "-ot" ov ]) cfg.tensorOverrides
        )
        ++ optionals (cfg.sleepIdleSeconds != null) [
          "--sleep-idle-seconds" (toString cfg.sleepIdleSeconds)
        ]
        ++ cfg.extraArgs;
    in
    {
      disabledModules = [ "services/misc/llama-cpp.nix" ];

      options.services.llama-cpp = {
        enable = mkEnableOption "local llama.cpp inference server (llama-server)";

        port = mkOption {
          type = types.port;
          default = 8079;
          description = "HTTP API port for llama-server (exposed on loopback and NetBird wt0)";
        };

        alias = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "qwen3.5-9b-heretic-butthead";
          description = "Model ID advertised by /v1/models (defaults to qwen3.5-9b-heretic-<hostname>)";
        };

        modelsDir = mkOption {
          type = types.path;
          default = "/var/lib/llama-models";
          description = "Directory where GGUF model files are stored (excluded from Kopia backups)";
        };

        modelUrl = mkOption {
          type = types.str;
          # Default to Qwen3.5-9B Ultra-Uncensored Heretic Q6_K (6.85 GiB, 0.0241 KL
          # divergence, hybrid DeltaNet linear attention -> tiny 64k KV cache) so
          # 12 GB GPUs keep 100% of weights + mmproj + 64k KV in VRAM.
          default = "https://huggingface.co/llmfan46/Qwen3.5-9B-Ultra-Uncensored-Heretic-GGUF/resolve/main/Qwen3.5-9B-Ultra-Uncensored-Heretic-Q6_K.gguf";
          description = "Hugging Face resolve URL for the primary GGUF model";
        };

        mmprojUrl = mkOption {
          type = types.nullOr types.str;
          default = "https://huggingface.co/llmfan46/Qwen3.5-9B-Ultra-Uncensored-Heretic-GGUF/resolve/main/Qwen3.5-9B-mmproj-BF16.gguf";
          description = "Optional Hugging Face resolve URL for the multimodal vision projector (mmproj)";
        };

        loraUrl = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Optional Hugging Face resolve URL for a GGUF LoRA adapter (loaded via --lora-scaled)";
        };

        loraScale = mkOption {
          type = types.str;
          default = "1.0";
          description = "Scale multiplier passed to --lora-scaled <file>:<scale> when loraUrl is set";
        };

        temp = mkOption {
          type = types.str;
          default = "0.7";
          description = "Default sampling temperature (--temp)";
        };

        topP = mkOption {
          type = types.str;
          default = "0.95";
          description = "Default top-p nucleus sampling (--top-p)";
        };

        topK = mkOption {
          type = types.str;
          default = "20";
          description = "Default top-k sampling (--top-k)";
        };

        minP = mkOption {
          type = types.str;
          default = "0.0";
          description = "Default min-p sampling (--min-p)";
        };

        draftModelUrl = mkOption {
          type = types.nullOr types.str;
          # Disabled by default when MoE experts live in CPU RAM: verifying a 6-token
          # draft batch activates ~5x as many distinct experts/layer in DDR4/DDR5
          # (~40/128 vs 8/128) and adds 500 MB VRAM + 201k-vocab drafter overhead.
          default = null;
          example = "https://huggingface.co/unsloth/Inkling-2-Mini-GGUF/resolve/main/Mainline_Support/dspark-Inkling-2-Mini-Q8_0.gguf_file";
          description = "Optional Hugging Face resolve URL for the speculative decoding draft model";
        };

        specType = mkOption {
          type = types.nullOr types.str;
          default = "draft-dspark";
          description = "Speculative decoding draft type passed via --spec-type when draftModelUrl is set";
        };

        specDraftMax = mkOption {
          type = types.nullOr types.ints.positive;
          default = 5;
          description = "Maximum drafted tokens per step (--spec-draft-n-max)";
        };

        specProbabilistic = mkOption {
          type = types.bool;
          default = true;
          description = "Enable --spec-draft-sampling probabilistic rejection sampling for positive temperatures";
        };

        parallel = mkOption {
          type = types.ints.positive;
          default = 1;
          description = "Number of concurrent server slots (--parallel); 1 avoids 4x 48-layer recurrent conv state overhead";
        };

        ctxSize = mkOption {
          type = types.ints.positive;
          default = 65536;
          description = "Prompt context window size (--ctx-size)";
        };

        cacheTypeK = mkOption {
          type = types.str;
          default = "q8_0";
          description = "KV cache K data type (-ctk); q8_0 halves 64k KV VRAM with negligible quality impact";
        };

        cacheTypeV = mkOption {
          type = types.str;
          default = "q8_0";
          description = "KV cache V data type (-ctv); q8_0 halves 64k KV VRAM with negligible quality impact";
        };

        threads = mkOption {
          type = types.nullOr types.ints.positive;
          default = null;
          description = "CPU thread count for generation (--threads); set to physical/P-core count";
        };

        threadsBatch = mkOption {
          type = types.nullOr types.ints.positive;
          default = null;
          description = "CPU thread count for batch/prompt processing (--threads-batch); defaults to threads";
        };

        cpuAffinity = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "0-15";
          description = "Optional systemd CPUAffinity mask (e.g. '0-15' to pin hybrid Intel CPUs to P-cores)";
        };

        gpuBackend = mkOption {
          type = types.enum [ "none" "cuda" "rocm" "vulkan" ];
          default = "none";
          description = "GPU backend for llama.cpp";
        };

        cudaArch = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "86";
          description = "Target CUDA SM architecture (e.g. '86' for RTX 3060 Ampere, '89' for RTX 3500 Ada)";
        };

        cudaUnifiedMemory = mkOption {
          type = types.bool;
          # Keep OFF on discrete PCIe GPUs: cudaMallocManaged causes severe LRU
          # PCIe page-fault thrashing (~1-3 tok/s) whenever working set > VRAM,
          # and tricks --fit into reading /proc/meminfo instead of cudaMemGetInfo.
          # Use --fit on (fit = true) for explicit CPU-RAM MoE spillover instead.
          default = false;
          description = "Set GGML_CUDA_ENABLE_UNIFIED_MEMORY=1 (only recommended on true UMA hardware)";
        };

        nGpuLayers = mkOption {
          type = types.nullOr types.int;
          default = null;
          description = "Explicit -ngl override (leave null when fit = true so llama.cpp auto-fits VRAM + CPU MoE spillover)";
        };

        fit = mkOption {
          type = types.bool;
          default = true;
          description = "Enable llama.cpp --fit on to pin dense/KV in VRAM and spill excess MoE experts to system RAM";
        };

        fitTargetMiB = mkOption {
          type = types.ints.positive;
          default = 1024;
          description = "Free physical VRAM headroom in MiB (--fit-target) reserved for desktop/containers/mmproj";
        };

        tensorOverrides = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Explicit tensor buffer placement overrides (-ot); leave empty when fit = true";
        };

        sleepIdleSeconds = mkOption {
          type = types.nullOr types.ints.positive;
          default = null;
          example = 300;
          description = "Unload model/mmproj/KV from VRAM after N seconds of idleness (--sleep-idle-seconds); automatically reloads on the next inference request";
        };

        extraArgs = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Extra CLI arguments appended to llama-server";
        };

        extraEnvironment = mkOption {
          type = types.attrsOf types.str;
          default = { };
          description = "Extra environment variables set on llama-cpp.service";
        };
      };

      config = mkIf cfg.enable {
        # Fetch missing GGUF weights inside llama-cpp.service's Type=simple
        # wrapper instead of a blocking Type=oneshot dependency: downloading
        # ~18.5 GB over Wi-Fi (e.g. on laptops like tungsten) otherwise blocks
        # `switch-to-configuration` / `colmena apply` and boot for 10-30 min.
        systemd.services.llama-cpp = {
          description = "llama.cpp local inference server (${effectiveAlias})";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" "netbird.service" ];
          wants = [ "network-online.target" ];
          environment =
            optionalAttrs (cfg.gpuBackend == "cuda" && cfg.cudaUnifiedMemory) {
              GGML_CUDA_ENABLE_UNIFIED_MEMORY = "1";
            }
            // cfg.extraEnvironment;
          serviceConfig = {
            # Wrap in writeShellScript rather than passing escapeShellArgs directly
            # to ExecStart: systemd's own command-line parser unescapes backslashes
            # even inside single quotes, which would mangle regex escapes.
            ExecStart = pkgs.writeShellScript "llama-cpp-start" (''
              set -euo pipefail
              mkdir -p ${escapeShellArg cfg.modelsDir}
              ${concatMapStringsSep "\n" (item: ''
                if [ ! -s ${escapeShellArg item.dest} ]; then
                  echo "Downloading ${item.url} -> ${item.dest}"
                  ${pkgs.curl}/bin/curl -fL \
                    --connect-timeout 20 --speed-limit 65536 --speed-time 30 \
                    --retry 5 --retry-delay 5 -C - \
                    -o ${escapeShellArg "${item.dest}.part"} \
                    ${escapeShellArg item.url}
                  mv ${escapeShellArg "${item.dest}.part"} ${escapeShellArg item.dest}
                fi
              '') fetchItems}
            '' + optionalString (cfg.gpuBackend == "cuda") ''
              # Survive live `colmena apply` across nvidia-x11 bumps before reboot:
              # /run/opengl-driver points to the new driver while the kernel still
              # has the booted nvidia.ko loaded, causing libcuda NVRM API mismatch
              # and silent fallback to CPU. Prepend the booted driver's lib dir
              # when versions differ.
              kver="$(cat /sys/module/nvidia/version 2>/dev/null || true)"
              if [ -n "$kver" ] && [ ! -e "/run/opengl-driver/lib/libcuda.so.$kver" ]; then
                match_lib=""
                booted_gfx="$(${pkgs.gawk}/bin/awk '/\/run\/opengl-driver([[:space:]]|\x27)/ {print $NF}' /run/booted-system/etc/tmpfiles.d/graphics-driver.conf 2>/dev/null || true)"
                if [ -n "$booted_gfx" ] && [ -e "$booted_gfx/lib/libcuda.so.$kver" ]; then
                  match_lib="$booted_gfx/lib"
                else
                  for d in /nix/store/*-nvidia-x11-"$kver"*/lib; do
                    if [ -e "$d/libcuda.so.$kver" ]; then
                      match_lib="$d"
                      break
                    fi
                  done
                fi
                if [ -n "$match_lib" ]; then
                  echo "nvidia.ko ($kver) differs from /run/opengl-driver; prepending $match_lib to LD_LIBRARY_PATH until reboot" >&2
                  export LD_LIBRARY_PATH="$match_lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
                fi
              fi
            '' + ''
              exec ${escapeShellArgs serverArgs}
            '');
            Restart = "on-failure";
            RestartSec = 10;
            NoNewPrivileges = true;
            # GPU backends require /dev/nvidia* or /dev/dri — no DynamicUser.
          } // optionalAttrs (cfg.cpuAffinity != null) {
            CPUAffinity = cfg.cpuAffinity;
          };
        };

        # Stop CUDA llama-cpp BEFORE nvidia-suspend/nvidia-hibernate dumps VRAM
        # (avoids dumping ~8.5 GiB of model weights + active CUDA UVM context
        # across sleep, which hangs nvidia-open/GSP on wake), then restart on resume.
        systemd.services.llama-cpp-pre-sleep = mkIf (cfg.gpuBackend == "cuda") {
          description = "Stop llama.cpp CUDA server before suspend/hibernate";
          before = [ "sleep.target" "nvidia-suspend.service" "nvidia-hibernate.service" ];
          wantedBy = [ "sleep.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${config.systemd.package}/bin/systemctl stop llama-cpp.service";
          };
        };

        systemd.services.llama-cpp-post-sleep = mkIf (cfg.gpuBackend == "cuda") {
          description = "Restart llama.cpp CUDA server after resume";
          after = [
            "suspend.target"
            "hibernate.target"
            "hybrid-sleep.target"
            "suspend-then-hibernate.target"
            "nvidia-resume.service"
          ];
          wantedBy = [
            "suspend.target"
            "hibernate.target"
            "hybrid-sleep.target"
            "suspend-then-hibernate.target"
          ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${config.systemd.package}/bin/systemctl start --no-block llama-cpp.service";
          };
        };

        # Reachable over the NetBird mesh (and loopback).
        networking.firewall.interfaces.wt0.allowedTCPPorts = [ cfg.port ];
      };
    };
}
