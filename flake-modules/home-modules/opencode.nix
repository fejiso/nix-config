{ ... }: {
  flake.modules.homeManager.opencode =
# opencode TUI agent with OpenRouter as the model provider.
# The API key lives in secrets/openrouter.yaml; edit with:
#   sops secrets/openrouter.yaml
# The OpenCode Go API key lives in secrets/opencodego.yaml; edit with:
#   sops secrets/opencodego.yaml
# The z.ai (GLM coding plan) API key lives in secrets/zai.yaml; edit with:
#   sops secrets/zai.yaml
{ config, lib, pkgs, inputs, hostname ? "", ... }:
let
  mkLlamaProvider = host: label: modelId: modelName: {
    npm = "@ai-sdk/openai-compatible";
    name = "llama.cpp (${label})";
    options = {
      baseURL =
        if hostname == host
        then "http://127.0.0.1:8079/v1"
        else "http://${host}.netbird.cloud:8079/v1";
      apiKey = "sk-no-key-required";
    };
    models.${modelId} = {
      name = "${modelName} (${label})";
      attachment = true;
      reasoning = true;
      tool_call = true;
      modalities = {
        input = [ "text" "image" ];
        output = [ "text" ];
      };
      limit = {
        context = 65536;
        output = 16384;
      };
    };
  };
in
{
  # personalProviders controls OpenRouter/OpenCode Go secret deployment.
  # Set to false on work machines that use a different AI backend.
  options.programs.opencode.personalProviders = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Deploy OpenRouter and OpenCode Go API keys via sops.";
  };

  config = lib.mkMerge [
    {
      programs.opencode = {
        enable = lib.mkDefault true;
        # opencode moves fast; track unstable. mkDefault so hosts where the
        # nix bun binary won't run (e.g. devdesktop) can set package = null and
        # install opencode from upstream while keeping nix-managed config.
        package = lib.mkDefault pkgs.unstable.opencode;
        cli.keybinds = {
          # default is ctrl+p, which clashes elsewhere
          command_list = "ctrl+i";
        };
      };
    }
    # Personal provider settings and secrets — skipped on work machines.
    (lib.mkIf config.programs.opencode.personalProviders {
      programs.opencode.settings = {
        model = "zai-coding-plan/glm-5.2";
        provider.openrouter.options.apiKey =
          "{file:${config.sops.secrets.openrouter-api-key.path}}";
        # Floor pricing for every OpenRouter model: route to the cheapest
        # provider. extraBody is merged into each request, so it applies
        # globally without naming models (the model picker has no :floor entry).
        provider.openrouter.options.extraBody.provider.sort = "price";
        provider.opencode-go.options.apiKey =
          "{file:${config.sops.secrets.opencodego-api-key.path}}";
        # z.ai GLM Coding Plan via the BUILT-IN `zai-coding-plan` provider
        # (auto-discovered from models.dev). We previously hand-rolled a custom
        # `provider.zai` that forced @ai-sdk/anthropic against
        # `api.z.ai/api/anthropic`, but that path hangs in opencode 1.17.9 (the
        # stream starts and then no chunks ever arrive — see opencode issues
        # #34126 / #34698 for the pending parser fix, and #31133 / #34672 for the
        # z.ai-specific transient network/retry bugs). The maintained
        # models.dev `zai-coding-plan` provider uses @ai-sdk/openai-compatible
        # against `api.z.ai/api/coding/paas/v4` and tracks the GLM streaming
        # quirks, so we lean on it instead of overriding npm/baseURL/models.
        # Only the API key needs supplying; pick another GLM with /models.
        provider."zai-coding-plan".options.apiKey =
          "{file:${config.sops.secrets.zai-api-key.path}}";
        # Local/mesh llama.cpp servers (uses loopback on the host itself,
        # NetBird mesh hostname everywhere else).
        provider."llama-butthead" = mkLlamaProvider "butthead" "butthead · RTX 3060 CUDA" "qwen3.5-9b-heretic-butthead" "Qwen3.5 9B Heretic";
        provider."llama-hierro" = mkLlamaProvider "hierro" "hierro · CPU" "qwen4-35b-a3b-heretic-hierro" "Qwen4 35B-A3B Heretic";
        provider."llama-tungsten" = mkLlamaProvider "tungsten" "tungsten · RTX 3500 Ada CUDA" "qwen3.5-9b-heretic-tungsten" "Qwen3.5 9B Heretic";
        lsp = true;
        # /usage — show the z.ai (GLM coding plan) API usage limits. The key is
        # read at runtime from the sops path so nothing secret lands in the
        # (world-readable) nix store; the command body just hands the agent a
        # curl|jq pipeline to run and print verbatim.
        command.usage = {
          description = "Show z.ai API usage limits and quota.";
          template = ''
            Run this bash command and print its stdout verbatim, with no commentary:

            ```bash
            KEY="$(cat ${config.sops.secrets.zai-api-key.path})"
            curl -sS 'https://api.z.ai/api/monitor/usage/quota/limit' \
              -H "Authorization: Bearer $KEY" | jq -r '
            "z.ai usage quota — plan level: \(.data.level)","",
            (.data.limits[] |
              "• \(.type): \(.percentage)% used",
              (if .remaining != null then "    remaining: \(.remaining) / \(.usage)" else empty end),
              "    resets: \(.nextResetTime/1000|strftime("%Y-%m-%d %H:%M UTC"))",
              "")'
            ```
          '';
        };
      };
      sops.secrets = {
        openrouter-api-key = {
          sopsFile = "${inputs.private}/secrets/openrouter.yaml";
          key = "openrouter_api_key";
          path = "${config.home.homeDirectory}/.local/share/opencode/openrouter-api-key";
          mode = "0600";
        };
        opencodego-api-key = {
          sopsFile = "${inputs.private}/secrets/opencodego.yaml";
          key = "opencodego_api_key";
          path = "${config.home.homeDirectory}/.local/share/opencode/opencodego-api-key";
          mode = "0600";
        };
        zai-api-key = {
          sopsFile = "${inputs.private}/secrets/zai.yaml";
          key = "zai_api_key";
          path = "${config.home.homeDirectory}/.local/share/opencode/zai-api-key";
          mode = "0600";
        };
      };
    })
  ];
};
}
