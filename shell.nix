let
  pkgs = import <nixpkgs> { };

  claudeFHS = pkgs.buildFHSEnv {
    name = "claude-fhs";
    targetPkgs = p: with p; [
      stdenv.cc.cc.lib
      zlib
      glib
      nss
      nspr
      dbus
      atk
      cups
      libdrm
      gtk3
      pango
      cairo
      xorg.libX11
      xorg.libXcomposite
      xorg.libXdamage
      xorg.libXext
      xorg.libXfixes
      xorg.libXrandr
      xorg.libxcb
      expat
      alsa-lib
      at-spi2-atk
      at-spi2-core
      libxkbcommon
      mesa
    ];
    runScript = "";
  };
in

pkgs.mkShell {
  packages = with pkgs; [
    bash
    python3
    lua5_1
    shellcheck
    gnutar
    gzip
    util-linux
    coreutils
    findutils
    diffutils
    gnugrep
    gnused
    systemd
    git
    ripgrep
    curl
    claudeFHS
  ];

  shellHook = ''
  export PATH="$HOME/.local/bin:$PATH"
  CLAUDE_VERSION_CACHE="$HOME/.cache/claude-version"

  # Check if Claude needs update (daily check)
  _claude_check_update() {
    local claude_bin="$HOME/.local/bin/claude"
    local cache_file="$CLAUDE_VERSION_CACHE"
    local check_interval=86400  # 24 hours in seconds

    mkdir -p "$(dirname "$cache_file")"

    # Skip if checked recently
    if [[ -f "$cache_file" ]]; then
      local last_check=$(stat -c %Y "$cache_file" 2>/dev/null || echo 0)
      local now=$(date +%s)
      if (( now - last_check < check_interval )); then
        return 0
      fi
    fi

    # Get current version
    local current_version=""
    if [[ -x "$claude_bin" ]]; then
      current_version=$(claude-fhs "$claude_bin" --version 2>/dev/null | head -1 || echo "")
    fi

    # Fetch latest version from install script
    echo "Checking for Claude updates..."
    local install_script=$(curl -fsSL https://claude.ai/install.sh 2>/dev/null)
    local latest_version=$(echo "$install_script" | grep -oP 'VERSION[=:]\s*["\x27]?\K[0-9]+\.[0-9]+\.[0-9]+' | head -1 || echo "")

    # If we can't determine latest, try npm registry as fallback
    if [[ -z "$latest_version" ]]; then
      latest_version=$(curl -fsSL https://registry.npmjs.org/@anthropic-ai/claude-code/latest 2>/dev/null | grep -oP '"version":\s*"\K[^"]+' || echo "")
    fi

    # Update cache with current check time and versions
    echo "checked=$(date +%s)" > "$cache_file"
    echo "current=$current_version" >> "$cache_file"
    echo "latest=$latest_version" >> "$cache_file"

    # Compare versions (simple string compare, works for semver)
    if [[ -n "$latest_version" && -n "$current_version" && "$current_version" != "$latest_version" ]]; then
      echo "Claude update available: $current_version -> $latest_version"
      echo "Run 'claude-update' to install the latest version."
      return 1
    elif [[ -n "$latest_version" && -z "$current_version" ]]; then
      return 1  # Not installed
    fi

    return 0
  }

  # Force update Claude to latest
  claude-update() {
    echo "Updating Claude to latest version..."
    claude-fhs bash -c 'curl -fsSL https://claude.ai/install.sh | bash'
    rm -f "$CLAUDE_VERSION_CACHE"  # Clear cache to force re-check
    local claude_bin="$HOME/.local/bin/claude"
    if [[ -x "$claude_bin" ]]; then
      local new_version=$(claude-fhs "$claude_bin" --version 2>/dev/null | head -1)
      echo "Claude updated to: $new_version"
    fi
  }
  export -f claude-update

  # Claude wrapper with auto-update check
  claude() {
    local claude_bin="$HOME/.local/bin/claude"

    # Check for updates (non-blocking, just notifies)
    _claude_check_update

    if [[ -x "$claude_bin" ]]; then
      claude-fhs "$claude_bin" "$@"
    else
      echo "Claude not found. Installing inside FHS environment..."
      claude-fhs bash -c 'curl -fsSL https://claude.ai/install.sh | bash'
      if [[ -x "$claude_bin" ]]; then
        claude-fhs "$claude_bin" "$@"
      else
        echo "Installation failed."
        return 1
      fi
    fi
  }
  export -f claude

  echo "Zomboid Seasons open-server dev shell"
  echo "  gate: PZ_GAME_DIR=<game dir> scripts/gate.sh"
'';
}
