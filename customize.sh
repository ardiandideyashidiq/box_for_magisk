#!/system/bin/sh

# Script configuration variables
SKIPUNZIP=1
SKIPMOUNT=false
PROPFILE=true
POSTFSDATA=false
LATESTARTSERVICE=true

# Check installation conditions
if [ "$BOOTMODE" != true ]; then
  abort "-----------------------------------------------------------"
  ui_print "! Please install in Magisk/KernelSU/APatch Manager"
  ui_print "! Install from recovery is NOT supported"
  abort "-----------------------------------------------------------"
elif [ "$KSU" = true ] && [ "$KSU_VER_CODE" -lt 10670 ]; then
  abort "-----------------------------------------------------------"
  ui_print "! Please update your KernelSU and KernelSU Manager"
  abort "-----------------------------------------------------------"
fi

service_dir="/data/adb/service.d"
if [ "$KSU" = "true" ]; then
  ui_print "— KernelSU version: $KSU_VER ($KSU_VER_CODE)"
  [ "$KSU_VER_CODE" -lt 10683 ] && service_dir="/data/adb/ksu/service.d"
elif [ "$APATCH" = "true" ]; then
  APATCH_VER=$(cat "/data/adb/ap/version")
  ui_print "— APatch version: $APATCH_VER"
else
  ui_print "— Magisk version: $MAGISK_VER ($MAGISK_VER_CODE)"
fi

# Set up service directory and clean old installations
mkdir -p "${service_dir}"
if [ -d "/data/adb/modules/box_for_magisk" ]; then
  rm -rf "/data/adb/modules/box_for_magisk"
  ui_print "— Old module deleted."
fi

# Extract files and configure directories
ui_print "— Installing Box for Magisk/KernelSU/APatch"
unzip -o "$ZIPFILE" -x 'META-INF/*' -x 'webroot/*' -d "$MODPATH" >&2
if [ -d "/data/adb/box" ]; then
  ui_print "— Backup existing box data"
  temp_bak=$(mktemp -d "/data/adb/box/box.XXXXXXXXXX")
  temp_dir="${temp_bak}"
  mv /data/adb/box/* "${temp_dir}/"
  mv "$MODPATH/box/"* /data/adb/box/
  backup_box="true"
else
  mv "$MODPATH/box" /data/adb/
fi

# Directory creation and file extraction
ui_print "— Create directories..."
mkdir -p /data/adb/box/ /data/adb/box/run/ /data/adb/box/bin/xclash/
mkdir -p $MODPATH/system/bin

ui_print "— Extracting..."
ui_print "     ↳  uninstall.sh → $MODPATH"
ui_print "     ↳  box_service.sh → ${service_dir}"
ui_print "     ↳  sbfr → $MODPATH/system/bin"
unzip -j -o "$ZIPFILE" 'uninstall.sh' -d "$MODPATH" >&2
unzip -j -o "$ZIPFILE" 'box_service.sh' -d "${service_dir}" >&2
unzip -j -o "$ZIPFILE" 'sbfr' -d "$MODPATH/system/bin" >&2

# Set permissions
ui_print "— Setting permissions..."
set_perm_recursive $MODPATH 0 0 0755 0644
set_perm_recursive /data/adb/box/ 0 3005 0755 0644
set_perm_recursive /data/adb/box/scripts/ 0 3005 0755 0700
set_perm ${service_dir}/box_service.sh 0 0 0755
set_perm $MODPATH/uninstall.sh 0 0 0755
set_perm $MODPATH/system/bin/sbfr 0 0 0755

chmod ugo+x ${service_dir}/box_service.sh $MODPATH/uninstall.sh /data/adb/box/scripts/*

# Offline builds (see offline/) bundle prebuilt binaries in box/bin/.
# set_perm_recursive above left them 0644; make them executable now
# (box.service re-checks permissions at start regardless).
OFFLINE_BUILD=false
[ -f /data/adb/box/bin/.offline ] && OFFLINE_BUILD=true
for bundled_bin in yq curl xclash/meow; do
  [ -f "/data/adb/box/bin/${bundled_bin}" ] && chmod 0755 "/data/adb/box/bin/${bundled_bin}"
done

apply_mirror() {
  ui_print "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  ui_print "— Do you want to use the 'ghfast.top' ?"
  ui_print "     ↳  mirror to speed up downloads"
  ui_print "— [ Vol UP(+): Yes ]"
  ui_print "— [ Vol DOWN(-): No ]"
  START_TIME=$(date +%s)
  while true ; do
    NOW_TIME=$(date +%s)
    timeout 1 getevent -lc 1 2>&1 | grep KEY_VOLUME > "$TMPDIR/events"
    if [ $(( NOW_TIME - START_TIME )) -gt 9 ]; then
      ui_print "— No input detected after 10 seconds..."
      ui_print "— ghfast acceleration enabled."
      sed -i 's/use_ghproxy=.*/use_ghproxy="true"/' /data/adb/box/scripts/box.tool
      break
    elif $(cat $TMPDIR/events | grep -q KEY_VOLUMEUP); then
      ui_print "— ghfast acceleration enabled."
      sed -i 's/use_ghproxy=.*/use_ghproxy="true"/' /data/adb/box/scripts/box.tool
      break
    elif $(cat $TMPDIR/events | grep -q KEY_VOLUMEDOWN); then
      ui_print "— ghfast acceleration disabled."
      sed -i 's/use_ghproxy=.*/use_ghproxy="false"/' /data/adb/box/scripts/box.tool
      break
    fi
  done
}

if [ "$OFFLINE_BUILD" = "true" ]; then
  ui_print "— Offline build detected, skipping download mirror prompt"
else
  apply_mirror
  timeout 1 getevent -cl >/dev/null
fi

find_bin() {
  # Check the installed location (bundled payload / previous overlay),
  # not the update backup in $temp_bak: a binary already present here
  # needs no download prompt. On an online-zip update the payload has
  # no binaries, so this still prompts exactly as before and
  # restore_kernel() below falls back to the backup if skipped.
  check_bin() {
    local name="$1"
    local path="/data/adb/box/bin/$name"
    if [ -e "$path" ]; then
        ui_print "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        ui_print "— $name → ⭕ FOUND (bundled/existing, skipping download)"
        return 0
    else
        ui_print "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        ui_print "— $name → ❌ NOT FOUND"
        return 1
    fi
  }

  handle_download() {
    local bin="$1"
    local action=""
    case "$bin" in
      yq) action="upyq" ;;
      curl) action="upcurl" ;;
      *) action="all" ;;
    esac

  START_TIME=$(date +%s)
  while true; do
    NOW_TIME=$(date +%s)
    timeout 1 getevent -lc 1 2>&1 | grep KEY_VOLUME > "$TMPDIR/events"
    
    if [ $(( NOW_TIME - START_TIME )) -gt 9 ]; then
      ui_print "— No input detected after 10 seconds..."
      if [ "$bin" = "clash" ]; then
        ui_print "— Download enabled for clash."
        /data/adb/box/scripts/box.tool $action
      else
        ui_print "— Download disabled for $bin."
      fi
      break
    elif grep -q KEY_VOLUMEUP "$TMPDIR/events"; then
      ui_print "— Download enabled."
      /data/adb/box/scripts/box.tool $action
      break
    elif grep -q KEY_VOLUMEDOWN "$TMPDIR/events"; then
      ui_print "— Download disabled."
      break
    fi
    done
  }

  # List of binaries to check
  for bin in yq curl; do
    timeout 1 getevent -cl >/dev/null

    if check_bin "$bin"; then
      continue
    elif [ "$OFFLINE_BUILD" = "true" ]; then
      ui_print "— $bin → ❌ NOT FOUND (offline build, skipping download)"
      continue
    fi
    ui_print "— Do you want to download or update it?"
    ui_print "— [ Vol UP(+): Yes ]"
    ui_print "— [ Vol DOWN(-): No ]"
    handle_download "$bin"
    sleep 1
  done

  # Special case for clash
  if [ -e "/data/adb/box/bin/xclash/meow" ]; then
      ui_print "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      ui_print "— meow → ⭕ FOUND (bundled/existing, skipping download)"
  elif [ "$OFFLINE_BUILD" = "true" ]; then
      ui_print "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      ui_print "— meow → ❌ NOT FOUND (offline build, skipping download)"
  else
      ui_print "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      ui_print "— meow → ❌ NOT FOUND  "
      ui_print "— Do you want to download or update meow?"
      ui_print "— [ Vol UP(+): Yes ]"
      ui_print "— [ Vol DOWN(-): No ]"
      handle_download "clash"
  fi
}

find_bin
timeout 1 getevent -cl >/dev/null

restore_ini() {
  backup_ini="$temp_dir/settings.ini"
  target_ini="/data/adb/box/settings.ini"
  
  # List of keys to restore (separate with spaces)
  keys="network_mode ipv6 renew update_subscription subscription_url_clash name_clash_config clash_config name_provide_clash_config clash_provide_path enable_network_service_control use_module_on_wifi_disconnect use_module_on_wifi use_ssid_matching use_wifi_list_mode wifi_ssids_list inotify_log_enabled"
  
  for key in $keys; do
      value=$(grep "^$key=" "$backup_ini")
      if [ -n "$value" ]; then
          # Escape special characters to make it safe for sed
          esc_value=$(printf '%s\n' "$value" | sed -e 's/[&/\]/\\&/g')
          
          if grep -q "^$key=" "$target_ini"; then
              # Replace old line
              # sed -i "s|^$key=.*|$value|" "$target_ini"
              sed -i "s|^$key=.*|$esc_value|" "$target_ini"
          else
              # Append at the end of the file
              echo "$value" >> "$target_ini"
          fi
          ui_print "— Restored: $key"
      else
          ui_print "— Skipped: $key not found in backup"
      fi
  done
}

apply_ini() {
  ui_print "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  ui_print "— Would you like to restore settings.ini?"
  ui_print "— [ Vol UP(+): Yes ]"
  ui_print "— [ Vol DOWN(-): No ]"
  START_TIME=$(date +%s)
  while true ; do
    NOW_TIME=$(date +%s)
    timeout 1 getevent -lc 1 2>&1 | grep KEY_VOLUME > "$TMPDIR/events"
    if [ $(( NOW_TIME - START_TIME )) -gt 9 ]; then
      ui_print "— Skipped restoring settings.ini"
      break
    elif $(cat $TMPDIR/events | grep -q KEY_VOLUMEUP); then
      restore_ini
      break
    elif $(cat $TMPDIR/events | grep -q KEY_VOLUMEDOWN); then
      ui_print "— Skipped restoring settings.ini"
      break
    fi
  done
}

apply_ini
timeout 1 getevent -cl >/dev/null

# Restore backup configurations if present
if [ "${backup_box}" = "true" ]; then
  ui_print "— Restoring configurations..."
  ui_print "     ↳  clash"
  restore_config() {
    config_dir="$1"
    [ -d "${temp_dir}/${config_dir}" ] && cp -rf "${temp_dir}/${config_dir}/"* "/data/adb/box/${config_dir}/"
  }
  for dir in clash; do
    restore_config "$dir"
  done

  restore_kernel() {
    kernel_name="$1"
    if [ ! -f "/data/adb/box/bin/$kernel_name" ] && [ -f "${temp_dir}/bin/${kernel_name}" ]; then
      ui_print "— Restoring kernel ${kernel_name}..."
      cp -rf "${temp_dir}/bin/${kernel_name}" "/data/adb/box/bin/${kernel_name}"
    fi
  }

  for kernel in curl yq xclash/meow; do
    restore_kernel "$kernel"
  done

  ui_print "— Restoring..."
  ui_print "     ↳  *.logs"
  ui_print "     ↳  box.pid"
  ui_print "     ↳  uid.list"
  cp -rf "${temp_dir}/run/"* "/data/adb/box/run/"

  ui_print "— Restoring..."
  ui_print "     ↳  ap.list.cfg"
  ui_print "     ↳  crontab.cfg"
  ui_print "     ↳  package.list.cfg"
  cp -rf "${temp_dir}/ap.list.cfg" "/data/adb/box/ap.list.cfg"
  cp -rf "${temp_dir}/crontab.cfg" "/data/adb/box/crontab.cfg"
  cp -rf "${temp_dir}/package.list.cfg" "/data/adb/box/package.list.cfg"
fi

# Clash-only build: drop configs/binaries of removed cores from previous
# installs so /data/adb/box only carries clash data going forward.
if [ -d /data/adb/box/sing-box ] || [ -d /data/adb/box/xray ] || [ -d /data/adb/box/v2fly ] || [ -d /data/adb/box/hysteria ]; then
  ui_print "— Removing old non-clash cores (clash-only build)"
fi
for old_core in sing-box xray v2fly hysteria; do
  rm -rf "/data/adb/box/${old_core}" "/data/adb/box/bin/${old_core}"
done
rm -f /data/adb/box/bin/xclash/premium /data/adb/box/bin/xclash/mihomo
# meow replaces mihomo: built-in dashboard only, MMDB GeoIP only.
# GeoIP.dat is not read by meow; GeoSite.dat (capitalised, mihomo-era) is
# renamed to the lowercase geosite.dat meow looks for.
rm -rf /data/adb/box/clash/dashboard
rm -f /data/adb/box/clash/GeoIP.dat
if [ -f /data/adb/box/clash/GeoSite.dat ] && [ ! -f /data/adb/box/clash/geosite.dat ]; then
  mv /data/adb/box/clash/GeoSite.dat /data/adb/box/clash/geosite.dat
fi

# create_resolv() {
  # # Check if the resolv.conf file exists
  # if [ ! -f /system/etc/resolv.conf ]; then
    # # Ensure the target directory exists before writing the file
    # mkdir -p "$MODPATH/system/etc/security/cacerts/"
    # # Create resolv.conf with the specified nameservers
    # cat > "$MODPATH/system/etc/resolv.conf" <<EOF
# # nameserver 8.8.8.8
# # nameserver 1.1.1.1
# # nameserver 114.114.114.114
# EOF
  # fi
  # ui_print "— create $MODPATH/system/etc/resolv.conf"
# }
# create_resolv

# Update module description if no kernel binaries are found
[ -z "$(find /data/adb/box/bin -type f)" ] && sed -Ei 's/^description=(\[.*][[:space:]]*)?/description=[ 😱 Module installed but manual Kernel download required ] /g' $MODPATH/module.prop

# Customize module name based on environment
if [ "$KSU" = "true" ]; then
  sed -i "s/name=.*/name=Box for KernelSU/g" $MODPATH/module.prop
elif [ "$APATCH" = "true" ]; then
  sed -i "s/name=.*/name=Box for APatch/g" $MODPATH/module.prop
else
  sed -i "s/name=.*/name=Box for Magisk/g" $MODPATH/module.prop
fi
unzip -o "$ZIPFILE" 'webroot/*' -d "$MODPATH" >&2

# Clean up temporary files
ui_print "— Cleaning up leftover files"
rm -rf /data/adb/box/bin/.bin $MODPATH/box $MODPATH/sbfr $MODPATH/box_service.sh

ui_print ""
# Create a symbolic link to run /dev/sbfr as a shortcut to sbfr
ln -sf "$MODPATH/system/bin/sbfr" /dev/sbfr
ui_print "— Shortcut '/dev/sbfr' created."
ui_print "     ↳  You can now run: su -c /dev/sbfr"
ui_print ""
# Complete installation
ui_print "— Installation complete. Please reboot your device."
ui_print "— Report issues to t.me.taamarin"
