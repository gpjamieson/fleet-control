#!/bin/bash
# ==============================================================================
# UNIFIED CHROMEBOOK FLEET LIFECYCLE APPLIANCE (ft.sh — Acer C720/C740 & HP 11 G5)
# Tracks: Pre-Clone Golden Master Build & Post-Clone Lifecycle / Hot-Updates
# Includes: Low-RAM / Anti-SIGABRT (61696) Chrome, ZRAM (zstd), EarlyOOM,
#           Long-Press Power Protection, Lid-Close Poweroff, Battery Alerts,
#           Frozen Hot-Patching & GitHub Pages Policy Sync + SHA-256 OTA Updater
# ==============================================================================

set -euo pipefail

FLEET_VERSION="v2.2"
HEADLESS_UPDATE=0
if [ "${1:-}" = "--headless-update" ]; then
  HEADLESS_UPDATE=1
fi

if [ "$EUID" -ne 0 ]; then
  echo "[-] Error: Please run with sudo: sudo bash ft.sh"
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

# ------------------------------------------------------------------------------
# CORE HELPER FUNCTIONS
# ------------------------------------------------------------------------------

get_lower_dir() {
  if [ -d "/media/root-ro/etc" ]; then
    echo "/media/root-ro"
  else
    echo ""
  fi
}

ensure_lower_writable() {
  local lower_dir
  lower_dir=$(get_lower_dir)
  if [ -n "$lower_dir" ]; then
    mount -o remount,rw "$lower_dir" 2>/dev/null || true
  fi
}

get_overlay_status() {
  local current_mount
  local next_boot
  local installed_ver
  local lower_dir
  lower_dir=$(get_lower_dir)

  if df -h / | grep -qE 'overlayroot|overlay'; then
    current_mount="FROZEN (RAM tmpfs)"
  else
    current_mount="MAINTENANCE (Read-Write disk)"
  fi

  if [ -n "$lower_dir" ] && [ -f "$lower_dir/etc/fleet-version" ]; then
    installed_ver=$(cat "$lower_dir/etc/fleet-version" 2>/dev/null || echo "unknown")
  elif [ -f "/etc/fleet-version" ]; then
    installed_ver=$(cat /etc/fleet-version 2>/dev/null || echo "unknown")
  else
    installed_ver="unversioned (pre-v2.0)"
  fi

  if [ -n "$lower_dir" ] && [ -f "$lower_dir/etc/overlayroot.conf" ]; then
    next_boot=$(grep -E '^[[:space:]]*overlayroot=' "$lower_dir/etc/overlayroot.conf" 2>/dev/null || echo "not configured")
  elif [ -f "/etc/overlayroot.conf" ]; then
    next_boot=$(grep -E '^[[:space:]]*overlayroot=' /etc/overlayroot.conf 2>/dev/null || echo "not configured")
  else
    next_boot="not installed"
  fi

  echo "  Fleet Version : $installed_ver (Script: $FLEET_VERSION)"
  echo "  Status        : $current_mount"
  echo "  Next Boot     : $next_boot"
}

# ------------------------------------------------------------------------------
# SHARED PROVISIONING SUBROUTINES
# ------------------------------------------------------------------------------

install_core_packages() {
  echo "[+] Updating apt and installing core desktop stack & firmware..."
  apt update
  apt install -y --no-install-recommends \
      xorg \
      x11-utils \
      openbox \
      nodm \
      network-manager \
      zram-tools \
      earlyoom \
      curl \
      wget \
      pulseaudio-utils \
      brightnessctl \
      pipewire \
      pipewire-pulse \
      wireplumber \
      alsa-ucm-conf \
      alsa-utils \
      linux-firmware \
      plymouth \
      plymouth-themes \
      overlayroot \
      maim \
      xclip \
      python3-minimal

  systemctl enable --now NetworkManager

  # Backlight udev rule
  cat << 'EOF' > /etc/udev/rules.d/90-backlight.rules
SUBSYSTEM=="backlight", ACTION=="add", RUN+="/bin/chgrp video /sys/class/backlight/%k/brightness", RUN+="/bin/chmod g+w /sys/class/backlight/%k/brightness"
EOF
  udevadm control --reload-rules && udevadm trigger
}

setup_users() {
  echo "[+] Setting up student user and masking teachertech audio..."
  if ! id "student" &>/dev/null; then
      adduser --gecos "" --disabled-password student
  fi

  usermod -aG audio,video,render student
  loginctl enable-linger student
  mkdir -p /home/student/Downloads

  loginctl disable-linger teachertech 2>/dev/null || true
  local teacher_uid
  teacher_uid=$(id -u teachertech 2>/dev/null || echo 1000)
  export XDG_RUNTIME_DIR="/run/user/$teacher_uid"
  systemctl --user -M teachertech@ mask pipewire pipewire.socket wireplumber pipewire-pulse pipewire-pulse.socket 2>/dev/null || true
}

setup_remote_policy_engine() {
  echo "[+] Installing GitHub Pages Policy Sync, OTA Updater & 3-State Local Override..."
  mkdir -p /etc/opt/chrome/policies/managed /etc/chromium/policies/managed
  echo "$FLEET_VERSION" > /etc/fleet-version

  cat << 'EOF' > /usr/local/bin/fleet-policy-sync.py
#!/usr/bin/env python3
import hashlib
import json
import os
import subprocess
import time
import urllib.request

BASE_URL = "https://gpjamieson.github.io/fleet-control"
POLICY_URL = f"{BASE_URL}/policy.json"
SCRIPT_URL = f"{BASE_URL}/ft.sh"
OVERRIDE_FILE = "/run/fleet-policy-override"
VERSION_FILE = "/etc/fleet-version"
STAGED_FILE = "/run/fleet-ota-staged"
STATE_FILE = "/run/fleet-ota-state"
SHUTDOWN_LOCK_FILE = "/run/fleet-shutdown-triggered"
BOOT_TIME = time.time()

CHROME_PATHS = [
    "/etc/opt/chrome/policies/managed/extensions.json",
    "/etc/chromium/policies/managed/extensions.json",
]

CATEGORIES = {
    "block_youtube": [
        "youtube.com",
        "youtube.ca",
        "youtu.be",
        "youtubekids.com",
        "youtube-nocookie.com",
    ],
    "block_ai": [
        "chatgpt.com",
        "openai.com",
        "claude.ai",
        "gemini.google.com",
        "perplexity.ai",
        "copilot.microsoft.com",
        "poe.com",
    ],
    "block_search": [
        "www.google.com/search",
        "www.google.com/webhp",
        "www.google.ca/search",
        "www.google.ca/webhp",
        "bing.com",
        "duckduckgo.com",
        "search.yahoo.com",
        "search.brave.com",
        "ecosia.org",
    ],
    "block_games": [
        "poki.com",
        "coolmathgames.com",
        "crazygames.com",
        "y8.com",
        "friv.com",
        "agar.io",
        "slither.io",
        "chess.com",
        "slope2game.io",
        "slope2-game.com",
        "slope2.online",
    ],
    "block_social": [
        "tiktok.com",
        "instagram.com",
        "snapchat.com",
        "discord.com",
        "reddit.com",
        "twitter.com",
        "x.com",
    ],
}

def read_file_str(path, default=""):
    try:
        with open(path, "r", encoding="utf-8") as f:
            return f.read().strip()
    except Exception:
        return default

def write_file_str(path, text):
    try:
        with open(path, "w", encoding="utf-8") as f:
            f.write(text.strip() + "\n")
    except Exception:
        pass

def show_student_notice(message, timeout_sec=60):
    try:
        subprocess.Popen(
            [
                "su", "-", "student", "-c",
                f'DISPLAY=:0 xmessage -center -timeout {int(timeout_sec)} -buttons "OK:0" "{message}"'
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass

def build_chrome_policy(cfg):
    blocked = set()
    for key, domains in CATEGORIES.items():
        if cfg.get(key, False):
            blocked.update(domains)

    for extra in cfg.get("extra_blocked_domains", []):
        if isinstance(extra, str) and extra.strip():
            blocked.add(extra.strip().lower())

    policy = {
        "ExtensionInstallForcelist": [
            "ddkjiahejlhfcafbddmgiahcphecmpfh;https://clients2.google.com/service/update2/crx"
        ],
        "HighEfficiencyModeEnabled": True,
        "IncognitoModeAvailability": 1,
        "BrowserGuestModeEnabled": False,
    }

    if blocked:
        policy["URLBlocklist"] = sorted(blocked)
        if cfg.get("block_youtube", False):
            policy["URLAllowlist"] = ["accounts.youtube.com"]

    return policy

def write_policy_files(policy_dict):
    rendered = json.dumps(policy_dict, indent=2) + "\n"
    for path in CHROME_PATHS:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        existing = ""
        if os.path.exists(path):
            try:
                with open(path, "r", encoding="utf-8") as f:
                    existing = f.read()
            except Exception:
                pass
        if existing != rendered:
            tmp_path = path + ".tmp"
            with open(tmp_path, "w", encoding="utf-8") as f:
                f.write(rendered)
            os.chmod(tmp_path, 0o644)
            os.replace(tmp_path, path)

def fetch_remote_config():
    url = f"{POLICY_URL}?t={int(time.time())}"
    req = urllib.request.Request(url, headers={"Cache-Control": "no-cache", "User-Agent": "FleetPolicySync/2.2"})
    with urllib.request.urlopen(req, timeout=8) as resp:
        data = json.loads(resp.read().decode("utf-8"))
        if isinstance(data, dict):
            return data
    return {}

def check_ota_and_power(cfg):
    # 1. Timestamp-gated remote shutdown with 60-second student warning banner
    shutdown_after = cfg.get("shutdown_after", 0)
    if isinstance(shutdown_after, (int, float)) and shutdown_after > BOOT_TIME:
        age = time.time() - shutdown_after
        already_triggered = read_file_str(SHUTDOWN_LOCK_FILE, "")
        if 0 <= age < 300 and already_triggered != str(int(shutdown_after)):
            write_file_str(SHUTDOWN_LOCK_FILE, str(int(shutdown_after)))
            show_student_notice(
                "TEACHER NOTICE: This Chromebook will shut down in 60 seconds. Save and submit your work now!",
                timeout_sec=60
            )
            for remaining in range(60, 0, -5):
                write_file_str(STATE_FILE, f"SHUTDOWN IN {remaining}s...")
                time.sleep(5)
            write_file_str(STATE_FILE, "SHUTTING DOWN NOW...")
            subprocess.run(["/bin/systemctl", "poweroff"], check=False)
            return

    # 2. SHA-256 verified OTA script update
    target_ver = str(cfg.get("target_version", "")).strip()
    expected_sha = str(cfg.get("script_sha256", "")).strip().lower()
    current_ver = read_file_str(VERSION_FILE, "")
    staged_ver = read_file_str(STAGED_FILE, "")

    if not target_ver or len(expected_sha) != 64:
        if staged_ver and staged_ver != current_ver:
            write_file_str(STATE_FILE, f"UPDATE PENDING REBOOT ({staged_ver})")
        else:
            write_file_str(STATE_FILE, "idle")
        return

    if target_ver == current_ver:
        write_file_str(STATE_FILE, "up to date")
        return

    if target_ver == staged_ver:
        write_file_str(STATE_FILE, f"UPDATE PENDING REBOOT ({target_ver})")
        return

    write_file_str(STATE_FILE, f"DOWNLOADING ({target_ver})...")
    url = f"{SCRIPT_URL}?t={int(time.time())}"
    req = urllib.request.Request(url, headers={"Cache-Control": "no-cache", "User-Agent": "FleetPolicySync/2.2"})
    with urllib.request.urlopen(req, timeout=20) as resp:
        script_bytes = resp.read()

    actual_sha = hashlib.sha256(script_bytes).hexdigest().lower()
    if actual_sha != expected_sha:
        write_file_str(STATE_FILE, f"SHA MISMATCH ({target_ver})")
        return

    tmp_script = "/tmp/ft-ota.sh"
    with open(tmp_script, "wb") as f:
        f.write(script_bytes)
    os.chmod(tmp_script, 0o755)

    write_file_str(STATE_FILE, f"UPDATE IN PROGRESS ({target_ver})...")
    res = subprocess.run(["/bin/bash", tmp_script, "--headless-update"], check=False)
    if res.returncode == 0:
        write_file_str(STAGED_FILE, target_ver)
        write_file_str(STATE_FILE, f"UPDATE PENDING REBOOT ({target_ver})")
    else:
        write_file_str(STATE_FILE, f"UPDATE FAILED ({target_ver}, rc={res.returncode})")

def sync_once():
    mode = ""
    if os.path.exists(OVERRIDE_FILE):
        mode = read_file_str(OVERRIDE_FILE, "lock").lower()

    if mode == "unlock":
        write_policy_files(build_chrome_policy({}))
        return

    if mode == "lock" or os.path.exists(OVERRIDE_FILE):
        cfg = {
            "block_youtube": True,
            "block_ai": True,
            "block_search": True,
            "block_games": True,
            "block_social": True,
            "extra_blocked_domains": [],
        }
        write_policy_files(build_chrome_policy(cfg))
        return

    try:
        cfg = fetch_remote_config()
    except Exception:
        cfg = {}

    write_policy_files(build_chrome_policy(cfg))
    try:
        check_ota_and_power(cfg)
    except Exception:
        pass

if __name__ == "__main__":
    import sys
    if "--once" in sys.argv:
        sync_once()
        sys.exit(0)
    while True:
        try:
            sync_once()
        except Exception:
            pass
        time.sleep(30)
EOF
  chmod 755 /usr/local/bin/fleet-policy-sync.py

  cat << 'EOF' > /usr/local/bin/toggle-local-lockdown.sh
#!/bin/bash
set -euo pipefail
OVERRIDE="/run/fleet-policy-override"
ACTION="${1:-cycle}"

if [ "$ACTION" = "unlock" ]; then
  echo "unlock" > "$OVERRIDE"
  /usr/local/bin/fleet-policy-sync.py --once
  echo "LOCAL UNLOCK (Everything Open)"
  exit 0
fi

if [ ! -f "$OVERRIDE" ]; then
  echo "lock" > "$OVERRIDE"
  /usr/local/bin/fleet-policy-sync.py --once
  echo "LOCAL LOCKDOWN (All Blocked)"
else
  CUR=$(cat "$OVERRIDE" 2>/dev/null || echo "lock")
  if [ "$CUR" = "lock" ]; then
    echo "unlock" > "$OVERRIDE"
    /usr/local/bin/fleet-policy-sync.py --once
    echo "LOCAL UNLOCK (Everything Open)"
  else
    rm -f "$OVERRIDE"
    /usr/local/bin/fleet-policy-sync.py --once
    echo "AUTO (GitHub Sync)"
  fi
fi
EOF
  chmod 755 /usr/local/bin/toggle-local-lockdown.sh

  cat << 'EOF' > /etc/sudoers.d/student-fleet-lockdown
student ALL=(root) NOPASSWD: /usr/local/bin/toggle-local-lockdown.sh
EOF
  chmod 440 /etc/sudoers.d/student-fleet-lockdown

  cat << 'EOF' > /etc/systemd/system/fleet-policy-sync.service
[Unit]
Description=Chromebook Fleet GitHub Pages Policy Sync
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 /usr/local/bin/fleet-policy-sync.py
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

  /usr/local/bin/fleet-policy-sync.py --once || true
  systemctl daemon-reload 2>/dev/null || true
  systemctl enable fleet-policy-sync.service 2>/dev/null || true
  systemctl restart fleet-policy-sync.service 2>/dev/null || true
}

install_chrome_and_policy() {
  echo "[+] Installing Google Chrome and applying managed policy engine..."
  wget -q https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb -O /tmp/chrome.deb
  apt install -y /tmp/chrome.deb
  rm -f /tmp/chrome.deb

  setup_remote_policy_engine
}

setup_nodm() {
  echo "[+] Configuring nodm auto-login..."
  sed -i 's/^NODM_ENABLED=.*/NODM_ENABLED=true/' /etc/default/nodm
  sed -i 's/^NODM_USER=.*/NODM_USER=student/' /etc/default/nodm
  sed -i 's|^NODM_XSESSION=.*|NODM_XSESSION=/home/student/.xsession|' /etc/default/nodm

  if ! grep -q "pam_systemd.so" /etc/pam.d/nodm; then
      echo "session   required    pam_systemd.so" >> /etc/pam.d/nodm
  fi
  systemctl enable nodm
}

apply_power_key_protection() {
  echo "[+] Enforcing long-press power button & immediate lid-close shutdown..."
  mkdir -p /etc/systemd/logind.conf.d
  cat << 'EOF' > /etc/systemd/logind.conf.d/ignore-power-tap.conf
[Login]
HandlePowerKey=ignore
HandlePowerKeyLongPress=poweroff
HandleLidSwitch=poweroff
HandleLidSwitchExternalPower=poweroff
LidSwitchIgnoreInhibited=yes
EOF
  systemctl restart systemd-logind 2>/dev/null || true
}

apply_memory_tuning() {
  echo "[+] Configuring ZRAM (100% zstd), EarlyOOM thresholds, and low-RAM sysctl..."
  cat << 'EOF' > /etc/default/zramswap
ALGO=zstd
PERCENT=100
PRIORITY=100
EOF

  cat << 'EOF' > /etc/default/earlyoom
EARLYOOM_ARGS="-r 60 -m 4 -s 10"
EOF

  cat << 'EOF' > /etc/sysctl.d/99-lowram.conf
vm.swappiness=15
vm.vfs_cache_pressure=50
vm.watermark_boost_factor=0
EOF

  sysctl --system
  systemctl restart zramswap earlyoom 2>/dev/null || systemctl enable --now zramswap earlyoom
}

configure_boot_and_system() {
  echo "[+] Silencing GRUB boot and configuring Plymouth splash..."
  touch /etc/cloud/cloud-init.disabled 2>/dev/null || true
  rm -f /etc/default/grub.d/50-curtin-settings.cfg
  rm -f /etc/default/grub.d/*installer*.cfg

  if plymouth-set-default-theme -l | grep -q "ubuntu-logo"; then
      plymouth-set-default-theme -R ubuntu-logo || true
  else
      plymouth-set-default-theme -R spinner || true
  fi

  cat << 'EOF' > /etc/default/grub
GRUB_DEFAULT=0
GRUB_TIMEOUT_STYLE=hidden
GRUB_TIMEOUT=0
GRUB_RECORDFAIL_TIMEOUT=0
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash vt.global_cursor_default=0 loglevel=0"
GRUB_CMDLINE_LINUX=""
EOF

  update-grub
  update-initramfs -u

  apply_power_key_protection
  apply_memory_tuning

  cat << 'EOF' > /etc/ssh/sshd_config.d/teacher-only.conf
AllowUsers teachertech
PermitRootLogin no
EOF
  systemctl restart ssh
}

write_openbox_rc_xml() {
  cat << 'EOF' > /home/student/.config/openbox/rc.xml
<?xml version="1.0" encoding="UTF-8"?>
<openbox_config xmlns="http://openbox.org/3.4/rc">
  <applications>
    <application name="google-chrome*" class="Google-chrome*">
      <maximized>yes</maximized>
      <decorations>no</decorations>
    </application>
  </applications>
  <keyboard>
    <!-- Screen Brightness -->
    <keybind key="F6"><action name="Execute"><command>brightnessctl set 10%-</command></action></keybind>
    <keybind key="F7"><action name="Execute"><command>brightnessctl set +10%</command></action></keybind>
    <keybind key="XF86MonBrightnessDown"><action name="Execute"><command>brightnessctl set 10%-</command></action></keybind>
    <keybind key="XF86MonBrightnessUp"><action name="Execute"><command>brightnessctl set +10%</command></action></keybind>

    <!-- On-Demand Battery Status Popup (Ctrl + F6) -->
    <keybind key="C-F6"><action name="Execute"><command>bash -c 'CAP=$(cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -n1); STAT=$(cat /sys/class/power_supply/BAT*/status 2>/dev/null | head -n1); xmessage -center -timeout 4 -buttons "" "Battery: ${CAP:-?}% (${STAT:-Unknown})"'</command></action></keybind>

    <!-- Fleet Version & Live OTA Diagnostics Popup (Ctrl + Alt + Shift + V) -->
    <keybind key="C-A-S-v"><action name="Execute"><command>bash -c 'VER=$(cat /etc/fleet-version 2>/dev/null || echo unknown); OTA=$(cat /run/fleet-ota-state 2>/dev/null || echo idle); IP=$(hostname -I | awk "{print \$1}"); CAP=$(cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -n1); xmessage -center -timeout 5 -buttons "" "Host: $(hostname) | Fleet: $VER | OTA: $OTA | IP: ${IP:-offline} | Bat: ${CAP:-?}%"'</command></action></keybind>

    <!-- Secret 3-State Policy Override Cycle (Ctrl + Alt + Shift + L) -->
    <keybind key="C-A-S-l"><action name="Execute"><command>bash -c 'STATE=$(sudo /usr/local/bin/toggle-local-lockdown.sh cycle); xmessage -center -timeout 3 -buttons "" "Fleet Policy: $STATE"'</command></action></keybind>

    <!-- Direct Local Unlock Hotkey (Ctrl + Alt + Shift + U) -->
    <keybind key="C-A-S-u"><action name="Execute"><command>bash -c 'STATE=$(sudo /usr/local/bin/toggle-local-lockdown.sh unlock); xmessage -center -timeout 3 -buttons "" "Fleet Policy: $STATE"'</command></action></keybind>

    <!-- Audio Controls via pactl -->
    <keybind key="F8"><action name="Execute"><command>pactl set-sink-mute @DEFAULT_SINK@ toggle</command></action></keybind>
    <keybind key="F9"><action name="Execute"><command>pactl set-sink-volume @DEFAULT_SINK@ -5%</command></action></keybind>
    <keybind key="F10"><action name="Execute"><command>pactl set-sink-volume @DEFAULT_SINK@ +5%</command></action></keybind>
    <keybind key="XF86AudioMute"><action name="Execute"><command>pactl set-sink-mute @DEFAULT_SINK@ toggle</command></action></keybind>
    <keybind key="XF86AudioLowerVolume"><action name="Execute"><command>pactl set-sink-volume @DEFAULT_SINK@ -5%</command></action></keybind>
    <keybind key="XF86AudioRaiseVolume"><action name="Execute"><command>pactl set-sink-volume @DEFAULT_SINK@ +5%</command></action></keybind>

    <!-- Screenshot Hotkeys -->
    <keybind key="C-F5"><action name="Execute"><command>bash -c 'F=/home/student/Downloads/screenshot_$(date +%s).png; maim "$F" &amp;&amp; xclip -selection clipboard -t image/png "$F"'</command></action></keybind>
    <keybind key="Print"><action name="Execute"><command>bash -c 'F=/home/student/Downloads/screenshot_$(date +%s).png; maim "$F" &amp;&amp; xclip -selection clipboard -t image/png "$F"'</command></action></keybind>
    <keybind key="C-S-F5"><action name="Execute"><command>bash -c 'F=/home/student/Downloads/snip_$(date +%s).png; maim -s "$F" &amp;&amp; xclip -selection clipboard -t image/png "$F"'</command></action></keybind>
  </keyboard>
</openbox_config>
EOF
}

write_autostart_watchdog() {
  cat << 'EOF' > /home/student/.config/openbox/autostart
xset s off -dpms

# Low-Battery Warning Watchdog (alerts when discharging at <= 15%)
(
  while true; do
    CAP=$(cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -n1)
    STAT=$(cat /sys/class/power_supply/BAT*/status 2>/dev/null | head -n1)
    if [ "$STAT" = "Discharging" ] && [ -n "$CAP" ] && [ "$CAP" -le 15 ]; then
      xmessage -center -buttons "OK:0" "LOW BATTERY ($CAP%) — Plug in your Chromebook charger now!"
      sleep 300
    fi
    sleep 60
  done
) &

# Chrome Kiosk Watchdog
while true; do
    google-chrome-stable \
        --no-first-run \
        --no-default-browser-check \
        --start-maximized \
        --disable-features=TranslateUI \
        --disk-cache-size=52428800 \
        --media-cache-size=52428800 \
        --disable-gpu-compositing \
        "https://accounts.google.com/AccountChooser?continue=https://classroom.google.com"
    sleep 1
done &
EOF
}

# ------------------------------------------------------------------------------
# TRACK 1: PRE-CLONE PROVISIONING ROUTINES
# ------------------------------------------------------------------------------

provision_acer() {
  echo ""
  echo "=================================================="
  echo " PROVISIONING: ACER C720 / C740 (Broadwell/Haswell)"
  echo "=================================================="
  install_core_packages
  setup_users
  install_chrome_and_policy
  setup_nodm

  echo "[+] Pinning ALSA defaults to Card 1..."
  cat << 'EOF' > /etc/asound.conf
defaults.pcm.card 1
defaults.ctl.card 1
EOF

  mkdir -p /home/student/.config/openbox
  write_openbox_rc_xml
  write_autostart_watchdog

  cat << 'EOF' > /home/student/.xsession
#!/bin/sh
dbus-update-activation-environment --systemd --all 2>/dev/null

amixer -c 1 set Master 100% unmute 2>/dev/null || true
amixer -c 1 set Speaker 100% unmute 2>/dev/null || true
amixer -c 1 set DAC1 100% unmute 2>/dev/null || true
amixer -c 1 set Headphone 100% unmute 2>/dev/null || true

systemctl --user start pipewire pipewire-pulse wireplumber 2>/dev/null || true
exec openbox-session
EOF

  chmod +x /home/student/.xsession
  chown -R student:student /home/student

  configure_boot_and_system

  echo ""
  echo "[+] Acer C720/C740 Provisioning Complete ($FLEET_VERSION)!"
  read -r -p "Press [Enter] to return to menu..."
}

provision_hp() {
  echo ""
  echo "=================================================="
  echo " PROVISIONING: HP CHROMEBOOK 11 G5 (Braswell)"
  echo "=================================================="
  install_core_packages
  setup_users
  install_chrome_and_policy
  setup_nodm

  mkdir -p /home/student/.config/openbox
  write_openbox_rc_xml
  write_autostart_watchdog

  cat << 'EOF' > /home/student/.xsession
#!/bin/sh
dbus-update-activation-environment --systemd --all 2>/dev/null
systemctl --user start pipewire pipewire-pulse wireplumber 2>/dev/null || true
exec openbox-session
EOF

  chmod +x /home/student/.xsession
  chown -R student:student /home/student

  sudo -u student DISPLAY=:0 openbox --reconfigure 2>/dev/null || true

  configure_boot_and_system

  echo ""
  echo "[+] HP Chromebook 11 G5 Provisioning Complete ($FLEET_VERSION)!"
  read -r -p "Press [Enter] to return to menu..."
}

preclone_scrub() {
  echo ""
  echo "[*] Scrubbing caches, lockfiles, and history for Clonezilla capture..."
  rm -rf /home/student/.cache/* 2>/dev/null || true
  rm -rf /home/student/Downloads/* 2>/dev/null || true
  rm -f /home/student/.config/google-chrome/Singleton* 2>/dev/null || true
  rm -f /run/fleet-policy-override /run/fleet-ota-staged /run/fleet-ota-state /run/fleet-shutdown-triggered 2>/dev/null || true

  if [ -f "/etc/overlayroot.conf" ]; then
    sed -i 's/^[[:space:]]*overlayroot=.*/overlayroot=""/' /etc/overlayroot.conf
  fi

  echo "[+] Sanitized. Machine is ready to be powered down for Clonezilla capture."
  echo ""
  read -r -p "Power off machine now? [y/N]: " CONFIRM_OFF
  if [[ "$CONFIRM_OFF" =~ ^[Yy]$ ]]; then
    poweroff
  fi
}

# ------------------------------------------------------------------------------
# TRACK 2: POST-CLONE DEPLOYMENT & FLEET LIFECYCLE
# ------------------------------------------------------------------------------

run_deploy() {
  echo ""
  read -r -p "Enter unit identifier (e.g. 02 or 02-209): " RAW_INPUT
  if [ -z "$RAW_INPUT" ]; then
    echo "[-] No input entered. Aborting."
    return
  fi

  CLEAN_INPUT="${RAW_INPUT#cb}"
  CLEAN_INPUT="${CLEAN_INPUT#cb-}"
  NEW_HOST="cb${CLEAN_INPUT}"

  ensure_lower_writable
  local lower_dir
  lower_dir=$(get_lower_dir)

  echo ""
  echo "[1/4] Applying hostname: $NEW_HOST..."
  if [ -n "$lower_dir" ]; then
    echo "$NEW_HOST" > "$lower_dir/etc/hostname"
    sed -i "s/127.0.1.1.*/127.0.1.1\t$NEW_HOST/" "$lower_dir/etc/hosts"
  else
    hostnamectl set-hostname "$NEW_HOST" 2>/dev/null || echo "$NEW_HOST" > /etc/hostname
    sed -i "s/127.0.1.1.*/127.0.1.1\t$NEW_HOST/" /etc/hosts
  fi

  echo "[2/4] Purging Chrome locks and setting clean exit flags..."
  local target_home
  if [ -n "$lower_dir" ]; then
    target_home="$lower_dir/home/student"
  else
    target_home="/home/student"
  fi

  rm -f "$target_home/.config/google-chrome/Singleton"* 2>/dev/null || true
  if [ -f "$target_home/.config/google-chrome/Default/Preferences" ]; then
    sed -i 's/"exit_type":"Crashed"/"exit_type":"Normal"/' "$target_home/.config/google-chrome/Default/Preferences" 2>/dev/null || true
    sed -i 's/"exited_cleanly":false/"exited_cleanly":true/' "$target_home/.config/google-chrome/Default/Preferences" 2>/dev/null || true
  fi

  echo "[3/4] Arming Overlayroot for next boot..."
  local conf_file
  if [ -n "$lower_dir" ]; then
    conf_file="$lower_dir/etc/overlayroot.conf"
  else
    conf_file="/etc/overlayroot.conf"
  fi

  if [ -f "$conf_file" ]; then
    sed -i 's/^[[:space:]]*overlayroot=.*/overlayroot="tmpfs"/' "$conf_file"
  else
    echo 'overlayroot="tmpfs"' > "$conf_file"
  fi

  echo "[4/4] Deployment complete!"
  echo "=================================================="
  read -r -p "Press [Enter] to reboot into frozen kiosk mode..."
  reboot
}

run_unfreeze() {
  echo ""
  echo "[*] Switching to Maintenance Mode (Read-Write Disk)..."
  ensure_lower_writable
  local lower_dir
  lower_dir=$(get_lower_dir)
  local conf_file

  if [ -n "$lower_dir" ]; then
    conf_file="$lower_dir/etc/overlayroot.conf"
    sed -i 's/^[[:space:]]*overlayroot=.*/overlayroot=""/' "$conf_file"
    echo "[+] overlayroot disabled in $conf_file."
  elif [ -f "/etc/overlayroot.conf" ]; then
    conf_file="/etc/overlayroot.conf"
    sed -i 's/^[[:space:]]*overlayroot=.*/overlayroot=""/' "$conf_file"
    echo "[+] overlayroot disabled in /etc/overlayroot.conf."
  else
    echo "[-] Configuration file not found."
  fi

  echo ""
  read -r -p "Press [Enter] to reboot into maintenance mode..."
  reboot
}

run_maintenance_update() {
  echo ""
  if df -h / | grep -qE 'overlayroot|overlay'; then
    echo "=================================================="
    echo " HOT-PATCHING FROZEN SYSTEM ($FLEET_VERSION)"
    echo "=================================================="
    echo "[*] Machine is frozen; applying updates directly to physical SSD..."

    overlayroot-chroot /bin/bash -c '
      set -euo pipefail
      export DEBIAN_FRONTEND=noninteractive
      export NEEDRESTART_MODE=a

      echo "[1/5] Updating apt repositories and packages..."
      apt update
      apt --only-upgrade install -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" google-chrome-stable || true
      apt install -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" \
          x11-utils maim xclip brightnessctl alsa-ucm-conf linux-firmware python3-minimal

      echo "[2/5] Applying low-RAM ZRAM (zstd 100%), EarlyOOM & GitHub Policy/OTA Engine..."
      cat << "EOF" > /etc/default/zramswap
ALGO=zstd
PERCENT=100
PRIORITY=100
EOF
      cat << "EOF" > /etc/default/earlyoom
EARLYOOM_ARGS="-r 60 -m 4 -s 10"
EOF
      cat << "EOF" > /etc/sysctl.d/99-lowram.conf
vm.swappiness=15
vm.vfs_cache_pressure=50
vm.watermark_boost_factor=0
EOF

      mkdir -p /etc/opt/chrome/policies/managed /etc/chromium/policies/managed
      echo "'"$FLEET_VERSION"'" > /etc/fleet-version

      cat << "EOF" > /usr/local/bin/fleet-policy-sync.py
#!/usr/bin/env python3
import hashlib
import json
import os
import subprocess
import time
import urllib.request

BASE_URL = "https://gpjamieson.github.io/fleet-control"
POLICY_URL = f"{BASE_URL}/policy.json"
SCRIPT_URL = f"{BASE_URL}/ft.sh"
OVERRIDE_FILE = "/run/fleet-policy-override"
VERSION_FILE = "/etc/fleet-version"
STAGED_FILE = "/run/fleet-ota-staged"
STATE_FILE = "/run/fleet-ota-state"
SHUTDOWN_LOCK_FILE = "/run/fleet-shutdown-triggered"
BOOT_TIME = time.time()

CHROME_PATHS = [
    "/etc/opt/chrome/policies/managed/extensions.json",
    "/etc/chromium/policies/managed/extensions.json",
]

CATEGORIES = {
    "block_youtube": [
        "youtube.com",
        "youtube.ca",
        "youtu.be",
        "youtubekids.com",
        "youtube-nocookie.com",
    ],
    "block_ai": [
        "chatgpt.com",
        "openai.com",
        "claude.ai",
        "gemini.google.com",
        "perplexity.ai",
        "copilot.microsoft.com",
        "poe.com",
    ],
    "block_search": [
        "www.google.com/search",
        "www.google.com/webhp",
        "www.google.ca/search",
        "www.google.ca/webhp",
        "bing.com",
        "duckduckgo.com",
        "search.yahoo.com",
        "search.brave.com",
        "ecosia.org",
    ],
    "block_games": [
        "poki.com",
        "coolmathgames.com",
        "crazygames.com",
        "y8.com",
        "friv.com",
        "agar.io",
        "slither.io",
        "chess.com",
        "slope2game.io",
        "slope2-game.com",
        "slope2.online",
    ],
    "block_social": [
        "tiktok.com",
        "instagram.com",
        "snapchat.com",
        "discord.com",
        "reddit.com",
        "twitter.com",
        "x.com",
    ],
}

def read_file_str(path, default=""):
    try:
        with open(path, "r", encoding="utf-8") as f:
            return f.read().strip()
    except Exception:
        return default

def write_file_str(path, text):
    try:
        with open(path, "w", encoding="utf-8") as f:
            f.write(text.strip() + "\n")
    except Exception:
        pass

def show_student_notice(message, timeout_sec=60):
    try:
        subprocess.Popen(
            [
                "su", "-", "student", "-c",
                f'\''DISPLAY=:0 xmessage -center -timeout {int(timeout_sec)} -buttons "OK:0" "{message}"'\''
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass

def build_chrome_policy(cfg):
    blocked = set()
    for key, domains in CATEGORIES.items():
        if cfg.get(key, False):
            blocked.update(domains)

    for extra in cfg.get("extra_blocked_domains", []):
        if isinstance(extra, str) and extra.strip():
            blocked.add(extra.strip().lower())

    policy = {
        "ExtensionInstallForcelist": [
            "ddkjiahejlhfcafbddmgiahcphecmpfh;https://clients2.google.com/service/update2/crx"
        ],
        "HighEfficiencyModeEnabled": True,
        "IncognitoModeAvailability": 1,
        "BrowserGuestModeEnabled": False,
    }

    if blocked:
        policy["URLBlocklist"] = sorted(blocked)
        if cfg.get("block_youtube", False):
            policy["URLAllowlist"] = ["accounts.youtube.com"]

    return policy

def write_policy_files(policy_dict):
    rendered = json.dumps(policy_dict, indent=2) + "\n"
    for path in CHROME_PATHS:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        existing = ""
        if os.path.exists(path):
            try:
                with open(path, "r", encoding="utf-8") as f:
                    existing = f.read()
            except Exception:
                pass
        if existing != rendered:
            tmp_path = path + ".tmp"
            with open(tmp_path, "w", encoding="utf-8") as f:
                f.write(rendered)
            os.chmod(tmp_path, 0o644)
            os.replace(tmp_path, path)

def fetch_remote_config():
    url = f"{POLICY_URL}?t={int(time.time())}"
    req = urllib.request.Request(url, headers={"Cache-Control": "no-cache", "User-Agent": "FleetPolicySync/2.2"})
    with urllib.request.urlopen(req, timeout=8) as resp:
        data = json.loads(resp.read().decode("utf-8"))
        if isinstance(data, dict):
            return data
    return {}

def check_ota_and_power(cfg):
    shutdown_after = cfg.get("shutdown_after", 0)
    if isinstance(shutdown_after, (int, float)) and shutdown_after > BOOT_TIME:
        age = time.time() - shutdown_after
        already_triggered = read_file_str(SHUTDOWN_LOCK_FILE, "")
        if 0 <= age < 300 and already_triggered != str(int(shutdown_after)):
            write_file_str(SHUTDOWN_LOCK_FILE, str(int(shutdown_after)))
            show_student_notice(
                "TEACHER NOTICE: This Chromebook will shut down in 60 seconds. Save and submit your work now!",
                timeout_sec=60
            )
            for remaining in range(60, 0, -5):
                write_file_str(STATE_FILE, f"SHUTDOWN IN {remaining}s...")
                time.sleep(5)
            write_file_str(STATE_FILE, "SHUTTING DOWN NOW...")
            subprocess.run(["/bin/systemctl", "poweroff"], check=False)
            return

    target_ver = str(cfg.get("target_version", "")).strip()
    expected_sha = str(cfg.get("script_sha256", "")).strip().lower()
    current_ver = read_file_str(VERSION_FILE, "")
    staged_ver = read_file_str(STAGED_FILE, "")

    if not target_ver or len(expected_sha) != 64:
        if staged_ver and staged_ver != current_ver:
            write_file_str(STATE_FILE, f"UPDATE PENDING REBOOT ({staged_ver})")
        else:
            write_file_str(STATE_FILE, "idle")
        return

    if target_ver == current_ver:
        write_file_str(STATE_FILE, "up to date")
        return

    if target_ver == staged_ver:
        write_file_str(STATE_FILE, f"UPDATE PENDING REBOOT ({target_ver})")
        return

    write_file_str(STATE_FILE, f"DOWNLOADING ({target_ver})...")
    url = f"{SCRIPT_URL}?t={int(time.time())}"
    req = urllib.request.Request(url, headers={"Cache-Control": "no-cache", "User-Agent": "FleetPolicySync/2.2"})
    with urllib.request.urlopen(req, timeout=20) as resp:
        script_bytes = resp.read()

    actual_sha = hashlib.sha256(script_bytes).hexdigest().lower()
    if actual_sha != expected_sha:
        write_file_str(STATE_FILE, f"SHA MISMATCH ({target_ver})")
        return

    tmp_script = "/tmp/ft-ota.sh"
    with open(tmp_script, "wb") as f:
        f.write(script_bytes)
    os.chmod(tmp_script, 0o755)

    write_file_str(STATE_FILE, f"UPDATE IN PROGRESS ({target_ver})...")
    res = subprocess.run(["/bin/bash", tmp_script, "--headless-update"], check=False)
    if res.returncode == 0:
        write_file_str(STAGED_FILE, target_ver)
        write_file_str(STATE_FILE, f"UPDATE PENDING REBOOT ({target_ver})")
    else:
        write_file_str(STATE_FILE, f"UPDATE FAILED ({target_ver}, rc={res.returncode})")

def sync_once():
    mode = ""
    if os.path.exists(OVERRIDE_FILE):
        mode = read_file_str(OVERRIDE_FILE, "lock").lower()

    if mode == "unlock":
        write_policy_files(build_chrome_policy({}))
        return

    if mode == "lock" or os.path.exists(OVERRIDE_FILE):
        cfg = {
            "block_youtube": True,
            "block_ai": True,
            "block_search": True,
            "block_games": True,
            "block_social": True,
            "extra_blocked_domains": [],
        }
        write_policy_files(build_chrome_policy(cfg))
        return

    try:
        cfg = fetch_remote_config()
    except Exception:
        cfg = {}

    write_policy_files(build_chrome_policy(cfg))
    try:
        check_ota_and_power(cfg)
    except Exception:
        pass

if __name__ == "__main__":
    import sys
    if "--once" in sys.argv:
        sync_once()
        sys.exit(0)
    while True:
        try:
            sync_once()
        except Exception:
            pass
        time.sleep(30)
EOF
      chmod 755 /usr/local/bin/fleet-policy-sync.py

      cat << "EOF" > /usr/local/bin/toggle-local-lockdown.sh
#!/bin/bash
set -euo pipefail
OVERRIDE="/run/fleet-policy-override"
ACTION="${1:-cycle}"

if [ "$ACTION" = "unlock" ]; then
  echo "unlock" > "$OVERRIDE"
  /usr/local/bin/fleet-policy-sync.py --once
  echo "LOCAL UNLOCK (Everything Open)"
  exit 0
fi

if [ ! -f "$OVERRIDE" ]; then
  echo "lock" > "$OVERRIDE"
  /usr/local/bin/fleet-policy-sync.py --once
  echo "LOCAL LOCKDOWN (All Blocked)"
else
  CUR=$(cat "$OVERRIDE" 2>/dev/null || echo "lock")
  if [ "$CUR" = "lock" ]; then
    echo "unlock" > "$OVERRIDE"
    /usr/local/bin/fleet-policy-sync.py --once
    echo "LOCAL UNLOCK (Everything Open)"
  else
    rm -f "$OVERRIDE"
    /usr/local/bin/fleet-policy-sync.py --once
    echo "AUTO (GitHub Sync)"
  fi
fi
EOF
      chmod 755 /usr/local/bin/toggle-local-lockdown.sh

      cat << "EOF" > /etc/sudoers.d/student-fleet-lockdown
student ALL=(root) NOPASSWD: /usr/local/bin/toggle-local-lockdown.sh
EOF
      chmod 440 /etc/sudoers.d/student-fleet-lockdown

      cat << "EOF" > /etc/systemd/system/fleet-policy-sync.service
[Unit]
Description=Chromebook Fleet GitHub Pages Policy Sync
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 /usr/local/bin/fleet-policy-sync.py
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF
      systemctl enable fleet-policy-sync.service 2>/dev/null || true

      echo "[3/5] Ensuring backlight, long-press power & lid-close shutdown rules..."
      cat << "EOF" > /etc/udev/rules.d/90-backlight.rules
SUBSYSTEM=="backlight", ACTION=="add", RUN+="/bin/chgrp video /sys/class/backlight/%k/brightness", RUN+="/bin/chmod g+w /sys/class/backlight/%k/brightness"
EOF
      mkdir -p /etc/systemd/logind.conf.d
      cat << "EOF" > /etc/systemd/logind.conf.d/ignore-power-tap.conf
[Login]
HandlePowerKey=ignore
HandlePowerKeyLongPress=poweroff
HandleLidSwitch=poweroff
HandleLidSwitchExternalPower=poweroff
LidSwitchIgnoreInhibited=yes
EOF

      echo "[4/5] Rewriting Openbox rc.xml (Battery + Version + 3-State Override Hotkeys) & autostart..."
      mkdir -p /home/student/.config/openbox /home/student/Downloads
      cat << "EOF" > /home/student/.config/openbox/rc.xml
<?xml version="1.0" encoding="UTF-8"?>
<openbox_config xmlns="http://openbox.org/3.4/rc">
  <applications>
    <application name="google-chrome*" class="Google-chrome*">
      <maximized>yes</maximized>
      <decorations>no</decorations>
    </application>
  </applications>
  <keyboard>
    <keybind key="F6"><action name="Execute"><command>brightnessctl set 10%-</command></action></keybind>
    <keybind key="F7"><action name="Execute"><command>brightnessctl set +10%</command></action></keybind>
    <keybind key="XF86MonBrightnessDown"><action name="Execute"><command>brightnessctl set 10%-</command></action></keybind>
    <keybind key="XF86MonBrightnessUp"><action name="Execute"><command>brightnessctl set +10%</command></action></keybind>

    <keybind key="C-F6"><action name="Execute"><command>bash -c '\''CAP=$(cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -n1); STAT=$(cat /sys/class/power_supply/BAT*/status 2>/dev/null | head -n1); xmessage -center -timeout 4 -buttons "" "Battery: ${CAP:-?}% (${STAT:-Unknown})"'\''</command></action></keybind>

    <keybind key="C-A-S-v"><action name="Execute"><command>bash -c '\''VER=$(cat /etc/fleet-version 2>/dev/null || echo unknown); OTA=$(cat /run/fleet-ota-state 2>/dev/null || echo idle); IP=$(hostname -I | awk "{print \$1}"); CAP=$(cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -n1); xmessage -center -timeout 5 -buttons "" "Host: $(hostname) | Fleet: $VER | OTA: $OTA | IP: ${IP:-offline} | Bat: ${CAP:-?}%"'\''</command></action></keybind>

    <keybind key="C-A-S-l"><action name="Execute"><command>bash -c '\''STATE=$(sudo /usr/local/bin/toggle-local-lockdown.sh cycle); xmessage -center -timeout 3 -buttons "" "Fleet Policy: $STATE"'\''</command></action></keybind>
    <keybind key="C-A-S-u"><action name="Execute"><command>bash -c '\''STATE=$(sudo /usr/local/bin/toggle-local-lockdown.sh unlock); xmessage -center -timeout 3 -buttons "" "Fleet Policy: $STATE"'\''</command></action></keybind>

    <keybind key="F8"><action name="Execute"><command>pactl set-sink-mute @DEFAULT_SINK@ toggle</command></action></keybind>
    <keybind key="F9"><action name="Execute"><command>pactl set-sink-volume @DEFAULT_SINK@ -5%</command></action></keybind>
    <keybind key="F10"><action name="Execute"><command>pactl set-sink-volume @DEFAULT_SINK@ +5%</command></action></keybind>
    <keybind key="XF86AudioMute"><action name="Execute"><command>pactl set-sink-mute @DEFAULT_SINK@ toggle</command></action></keybind>
    <keybind key="XF86AudioLowerVolume"><action name="Execute"><command>pactl set-sink-volume @DEFAULT_SINK@ -5%</command></action></keybind>
    <keybind key="XF86AudioRaiseVolume"><action name="Execute"><command>pactl set-sink-volume @DEFAULT_SINK@ +5%</command></action></keybind>

    <keybind key="C-F5"><action name="Execute"><command>bash -c '\''F=/home/student/Downloads/screenshot_$(date +%s).png; maim "$F" &amp;&amp; xclip -selection clipboard -t image/png "$F"'\''</command></action></keybind>
    <keybind key="Print"><action name="Execute"><command>bash -c '\''F=/home/student/Downloads/screenshot_$(date +%s).png; maim "$F" &amp;&amp; xclip -selection clipboard -t image/png "$F"'\''</command></action></keybind>
    <keybind key="C-S-F5"><action name="Execute"><command>bash -c '\''F=/home/student/Downloads/snip_$(date +%s).png; maim -s "$F" &amp;&amp; xclip -selection clipboard -t image/png "$F"'\''</command></action></keybind>
  </keyboard>
</openbox_config>
EOF

      cat << "EOF" > /home/student/.config/openbox/autostart
xset s off -dpms

# Low-Battery Warning Watchdog (alerts when discharging at <= 15%)
(
  while true; do
    CAP=$(cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -n1)
    STAT=$(cat /sys/class/power_supply/BAT*/status 2>/dev/null | head -n1)
    if [ "$STAT" = "Discharging" ] && [ -n "$CAP" ] && [ "$CAP" -le 15 ]; then
      xmessage -center -buttons "OK:0" "LOW BATTERY ($CAP%) — Plug in your Chromebook charger now!"
      sleep 300
    fi
    sleep 60
  done
) &

# Chrome Kiosk Watchdog
while true; do
    google-chrome-stable \
        --no-first-run \
        --no-default-browser-check \
        --start-maximized \
        --disable-features=TranslateUI \
        --disk-cache-size=52428800 \
        --media-cache-size=52428800 \
        --disable-gpu-compositing \
        "https://accounts.google.com/AccountChooser?continue=https://classroom.google.com"
    sleep 1
done &
EOF

      echo "[5/5] Running Amnesia Scrub on SSD student profile..."
      rm -rf /home/student/.cache/* 2>/dev/null || true
      rm -rf /home/student/Downloads/* 2>/dev/null || true
      rm -f /home/student/.config/google-chrome/Singleton* 2>/dev/null || true
      chown -R student:student /home/student
    '

    if [ "$HEADLESS_UPDATE" -eq 1 ]; then
      echo "[+] Headless OTA SSD update ($FLEET_VERSION) complete. Will take effect on next reboot."
      exit 0
    fi

    echo ""
    echo "[+] SSD updated while frozen ($FLEET_VERSION)! A single reboot is required to load changes."
    read -r -p "Reboot now? [Y/n]: " CONFIRM_REB
    if [[ ! "$CONFIRM_REB" =~ ^[Nn]$ ]]; then
      reboot
    fi
    return
  fi

  echo "=================================================="
  echo " APPLYING FLEET MAINTENANCE & SOFTWARE UPDATES    "
  echo "=================================================="

  echo "[1/5] Updating apt repositories and packages..."
  apt update
  apt --only-upgrade install -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" google-chrome-stable || true
  apt install -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" \
      x11-utils maim xclip brightnessctl alsa-ucm-conf linux-firmware python3-minimal

  echo "[2/5] Applying low-RAM ZRAM (zstd 100%), EarlyOOM & GitHub Policy/OTA Engine..."
  apply_memory_tuning
  setup_remote_policy_engine

  echo "[3/5] Ensuring backlight, long-press power & lid-close shutdown rules..."
  cat << 'EOF' > /etc/udev/rules.d/90-backlight.rules
SUBSYSTEM=="backlight", ACTION=="add", RUN+="/bin/chgrp video /sys/class/backlight/%k/brightness", RUN+="/bin/chmod g+w /sys/class/backlight/%k/brightness"
EOF
  udevadm control --reload-rules && udevadm trigger
  apply_power_key_protection

  echo "[4/5] Rewriting Openbox rc.xml (Battery + Version + 3-State Override Hotkeys) & autostart..."
  mkdir -p /home/student/.config/openbox
  write_openbox_rc_xml
  write_autostart_watchdog
  chown -R student:student /home/student/.config
  sudo -u student DISPLAY=:0 openbox --reconfigure 2>/dev/null || true

  echo "[5/5] Running Amnesia Scrub on student profile..."
  rm -rf /home/student/.cache/* 2>/dev/null || true
  rm -rf /home/student/Downloads/* 2>/dev/null || true
  rm -f /home/student/.config/google-chrome/Singleton* 2>/dev/null || true

  chown -R student:student /home/student
  echo "[+] Maintenance complete ($FLEET_VERSION)."
  if [ "$HEADLESS_UPDATE" -eq 1 ]; then
    exit 0
  fi
  echo ""
  read -r -p "Press [Enter] to return to menu (select Option 7 when ready to freeze)..."
}

run_freeze() {
  echo ""
  echo "[*] Arming Overlayroot (tmpfs RAM overlay)..."
  ensure_lower_writable
  local lower_dir
  lower_dir=$(get_lower_dir)
  local conf_file

  if [ -n "$lower_dir" ]; then
    conf_file="$lower_dir/etc/overlayroot.conf"
  else
    conf_file="/etc/overlayroot.conf"
  fi

  if [ -f "$conf_file" ]; then
    sed -i 's/^[[:space:]]*overlayroot=.*/overlayroot="tmpfs"/' "$conf_file"
  else
    echo 'overlayroot="tmpfs"' > "$conf_file"
  fi

  echo "[+] Overlayroot armed."
  read -r -p "Press [Enter] to reboot into locked mode..."
  reboot
}

# ------------------------------------------------------------------------------
# INTERACTIVE MENU
# ------------------------------------------------------------------------------

if [ "$HEADLESS_UPDATE" -eq 1 ]; then
  run_maintenance_update
  exit 0
fi

show_menu() {
  clear
  echo "=================================================="
  echo "        CHROMEBOOK FLEET APPLIANCE (ft.sh)        "
  echo "=================================================="
  echo "  Hostname      : $(hostname)"
  get_overlay_status
  echo "=================================================="
  echo " [ TRACK 1: PRE-CLONE MASTER IMAGE BUILDING ]"
  echo "  1) Provision Master: Acer C720 / C740"
  echo "  2) Provision Master: HP Chromebook 11 G5"
  echo "  3) Pre-Clone Scrub (Clean locks & prep Clonezilla)"
  echo ""
  echo " [ TRACK 2: POST-CLONE LIFECYCLE & MAINTENANCE ]"
  echo "  4) Fast Deploy: Set Hostname & Freeze (Post-Clone)"
  echo "  5) Unfreeze -> Maintenance Mode (Read-Write Disk)"
  echo "  6) Update Machine (Hot-Patch if Frozen, or RW)"
  echo "  7) Freeze Machine -> Lock with Overlayroot"
  echo ""
  echo " [ UTILITY ]"
  echo "  8) Re-check Status / Refresh"
  echo "  9) Exit"
  echo "=================================================="
  read -r -p "Select an action [1-9]: " CHOICE
}

# Main Event Loop
while true; do
  show_menu
  case "$CHOICE" in
    1) provision_acer ;;
    2) provision_hp ;;
    3) preclone_scrub ;;
    4) run_deploy; break ;;
    5) run_unfreeze; break ;;
    6) run_maintenance_update ;;
    7) run_freeze; break ;;
    8) ;;
    9) echo "Exiting."; exit 0 ;;
    *) echo "Invalid option."; sleep 1 ;;
  esac
done
