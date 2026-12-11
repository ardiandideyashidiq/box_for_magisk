#!/system/bin/sh
# Validate settings.ini
if ! /system/bin/sh -n /data/adb/box/settings.ini 2>"/data/adb/box/run/settings_err.log"; then
  echo "Err: settings.ini contains a syntax error" | tee -a "/data/adb/box/run/settings_err.log"
  exit 1
fi

scripts_dir="${0%/*}"
source /data/adb/box/settings.ini

# user agent
user_agent="box_for_root"
# whether use ghproxy to accelerate github download
url_ghproxy="https://ghfast.top"
use_ghproxy="false"
# to enable/disable download the stable mihomo kernel
mihomo_stable="enable"

rev1="busybox wget --no-check-certificate -qO-"
if which curl >/dev/null; then
  rev1="curl --progress-bar --insecure -sL"
fi

# Updating files from URLs
upfile() {
  file="$1"
  update_url="$2"
  file_bak="${file}.bak"
  if [ -f "${file}" ]; then
    mv "${file}" "${file_bak}" || return 1
  fi
  # Use ghproxy
  if [ "${use_ghproxy}" == true ] && [[ "${update_url}" == @(https://github.com/*|https://raw.githubusercontent.com/*|https://gist.github.com/*|https://gist.githubusercontent.com/*) ]]; then
    update_url="${url_ghproxy}/${update_url}"
  fi
  # request
  if which curl >/dev/null; then
    # curl="$(which curl || echo /data/adb/box/bin/curl)"
    request="curl --progress-bar"
    request+=" -L"
    request+=" --insecure"
    request+=" --user-agent ${user_agent}"
    request+=" --connect-timeout 30 --max-time 180"
    request+=" -o ${file}"
    request+=" ${update_url}"
    echo "${yellow}${request}${normal}"
  else
    request="busybox wget"
    request+=" --no-check-certificate"
    request+=" --user-agent ${user_agent}"
    request+=" -O ${file}"
    request+=" ${update_url}"
    echo "${yellow}${request}${normal}"
  fi
  ${request} >&2 || {
    if [ -f "${file_bak}" ]; then
      mv "${file_bak}" "${file}" || true
    fi
    request_url=$(echo "${request}" | sed -E 's/(token=[^&]{6})[^&]*/\1*****/')
    log Error "Download ${request_url} failed"
    return 1
  }
  return 0
}

# Restart the binary, after stopping and running again
restart_box() {
  "${scripts_dir}/box.service" restart
  PID=$(busybox pidof clash)
  if [ -n "$PID" ]; then
    log Debug "clash Restart complete [$(date +"%F %R")]"
  else
    log Error "Failed to restart clash."
    ${scripts_dir}/box.iptables disable >/dev/null 2>&1
  fi
}

# Check Configuration
check() {
  log Info "Checking configuration for <clash>..."
  if ${bin_path} -t -d "${box_dir}/clash" -f "${clash_config}" 2>/dev/null; then
    log Info "${clash_config} passed"
  else
    log Error "Configuration check failed for clash"
    return 1
  fi
}

# reload base config
reload() {
  curl_command="curl"

  # Pastikan curl tersedia
  if ! command -v curl >/dev/null; then
    if [ ! -x "${bin_dir}/curl" ]; then
      log Debug "${bin_dir}/curl not found, downloading..."
      upcurl || { log Error "Failed to install curl"; return 1; }
    fi
    curl_command="${bin_dir}/curl"
  fi

  # Cek config sebelum reload
  if ! check; then
    log Error "Configuration check failed, aborting reload."
    return 1
  fi

  endpoint="http://${ip_port}/configs?force=true"

  if ${curl_command} -sS -X PUT \
    -H "Authorization: Bearer ${secret}" \
    "${endpoint}" \
    -d '{"path": "", "payload": ""}'; then
    log Info "clash configuration reloaded successfully."
  else
    log Error "clash configuration reload failed!"
    return 1
  fi
}

# Get latest curl
upcurl() {
  local arch
  case $(uname -m) in
    "aarch64") arch="aarch64" ;;
    "armv7l"|"armv8l") arch="armv7" ;;
    "i686")    arch="i686" ;;
    "x86_64")  arch="amd64" ;;
    *)
      log Warning "Unsupported architecture: $(uname -m)"
      return 1
      ;;
  esac
  log Info "Detected architecture: $(uname -m) -> ${arch}"

  # Backup existing curl if present
  log Info "Ensuring backup directory: ${bin_dir}/backup"
  mkdir -p "${bin_dir}/backup"
  if [ -f "${bin_dir}/curl" ]; then
    log Info "Backing up existing curl to ${bin_dir}/backup/curl.bak"
    cp "${bin_dir}/curl" "${bin_dir}/backup/curl.bak" >/dev/null 2>&1
  else
    log Debug "No existing curl binary found, skipping backup."
  fi

  # Fetch latest version from GitHub
  log Info "Fetching latest static-curl version..."
  local latest_version=$($rev1 "https://api.github.com/repos/stunnel/static-curl/releases" \
    | grep "tag_name" | busybox grep -oE "[0-9.]*" | head -1)

  if [ -z "$latest_version" ]; then
    log Error "Failed to retrieve latest static-curl version."
    return 1
  fi
  log Info "Latest curl version: ${latest_version}"

  # Download
  local download_link="https://github.com/stunnel/static-curl/releases/download/${latest_version}/curl-linux-${arch}-glibc-${latest_version}.tar.xz"
  log Info "Downloading from: ${download_link}"
  if ! upfile "${bin_dir}/curl.tar.xz" "${download_link}"; then
    log Error "Failed to download curl binary."
    return 1
  fi

  # Extract
  log Info "Extracting ${bin_dir}/curl.tar.xz..."
  if busybox tar -xJf "${bin_dir}/curl.tar.xz" -C "${bin_dir}" >/dev/null; then
    log Info "Extraction successful."
  else
    log Error "Failed to extract ${bin_dir}/curl.tar.xz"
    if cp "${bin_dir}/backup/curl.bak" "${bin_dir}/curl" >/dev/null 2>&1; then
      log Info "Restored curl from backup."
    else
      log Error "Failed to restore curl from backup."
      return 1
    fi
  fi

  # Permissions
  log Info "Setting ownership and permissions..."
  chown "${box_user_group}" "${bin_dir}/curl"
  chmod 0700 "${bin_dir}/curl"

  # Cleanup
  log Info "Removing archive: ${bin_dir}/curl.tar.xz"
  rm -f "${bin_dir}/curl.tar.xz"
  rm -f "${bin_dir}/SHA256SUMS"

  log Info "Curl update process completed."
}

# Get latest yq
upyq() {
  local arch platform
  case $(uname -m) in
    "aarch64")  arch="arm64"; platform="android" ;;
    "armv7l"|"armv8l") arch="arm";   platform="android" ;;
    "i686")     arch="386";   platform="android" ;;
    "x86_64")   arch="amd64"; platform="android" ;;
    *)
      log Warning "Unsupported architecture: $(uname -m)"
      return 1
      ;;
  esac
  log Info "Detected architecture: $(uname -m) -> platform=${platform}, arch=${arch}"

  # Backup existing yq if exists
  log Info "Ensuring backup directory: ${bin_dir}/backup"
  mkdir -p "${bin_dir}/backup"
  if [ -f "${box_dir}/bin/yq" ]; then
    log Info "Backing up existing yq to ${bin_dir}/backup/yq.bak"
    cp "${box_dir}/bin/yq" "${bin_dir}/backup/yq.bak" >/dev/null 2>&1
  else
    log Debug "No existing yq binary found, skipping backup."
  fi

  # Download link
  local download_link="https://github.com/taamarin/yq/releases/download/prerelease/yq_${platform}_${arch}"
  log Info "Downloading yq from: ${download_link}"
  if ! upfile "${box_dir}/bin/yq" "${download_link}"; then
    log Error "Failed to download yq binary."
    if cp "${bin_dir}/backup/yq.bak" "${box_dir}/bin/yq" >/dev/null 2>&1; then
      log Info "Restored yq from backup."
    else
      log Error "Failed to restore yq from backup."
    fi
    return 1
  fi

  # Permissions
  log Info "Setting ownership and permissions for yq"
  chown "${box_user_group}" "${box_dir}/bin/yq"
  chmod 0700 "${box_dir}/bin/yq"
  rm -f "${bin_dir}/yq.bak"

  log Info "yq update process completed."
}

# Check and update geoip and geosite
upgeox() {
  # su -c /data/adb/box/scripts/box.tool geox
  geodata_mode=$(busybox awk '!/^ *#/ && /geodata-mode:*./{print $2}' "${clash_config}")
  [ -z "${geodata_mode}" ] && geodata_mode=false

  if [ "${geodata_mode}" = "false" ]; then
    geoip_file="${box_dir}/clash/Country.mmdb"
    geoip_url="https://github.com/MetaCubeX/meta-rules-dat/raw/release/country-lite.mmdb"
  else
    geoip_file="${box_dir}/clash/GeoIP.dat"
    geoip_url="https://github.com/MetaCubeX/meta-rules-dat/raw/release/geoip-lite.dat"
  fi
  geosite_file="${box_dir}/clash/GeoSite.dat"
  geosite_url="https://github.com/MetaCubeX/meta-rules-dat/raw/release/geosite.dat"

  if [ "${update_geo}" = "true" ]; then
    log Info "clash daily updates GeoX \u2192 $(date)"

    log Info "Downloading GeoIP file from: ${geoip_url}"
    if upfile "${geoip_file}" "${geoip_url}"; then
      log Info "GeoIP file updated: ${geoip_file}"
    else
      log Error "Failed to download GeoIP file."
      return 1
    fi

    log Info "Downloading GeoSite file from: ${geosite_url}"
    if upfile "${geosite_file}" "${geosite_url}"; then
      log Info "GeoSite file updated: ${geosite_file}"
    else
      log Error "Failed to download GeoSite file."
      return 1
    fi

    log Info "Cleaning old backup files..."
    find "${box_dir}/clash" -maxdepth 1 -type f \( -name "*.db.bak" -o -name "*.dat.bak" -o -name "*.mmdb.bak" \) -delete >/dev/null

    log Info "Geo update completed \u2192 $(date)"
    return 0
  else
    log Info "Geo update disabled, skipping."
    return 1
  fi
}

# Check and update subscription
upsubs() {
  yq="yq"
  if ! command -v yq &>/dev/null; then
    if [ ! -e "${box_dir}/bin/yq" ]; then
      log Debug "yq file not found, start to download from github"
      ${scripts_dir}/box.tool upyq
    fi
    yq="${box_dir}/bin/yq"
  fi
      # Clash Subscription
      if [ -n "${subscription_url_clash[*]}" ]; then
        if [ "${update_subscription}" = "true" ]; then
          log Info "clash daily updates subscription → $(date)"

          # renew = true → just take the first index
          if [ "${renew}" = "true" ]; then
            urls=("${subscription_url_clash[0]}")
            cfgs=("${name_provide_clash_config[0]}")
          else
            # make sure the number of URLs and configs are the same
            if [ "${#subscription_url_clash[@]}" -ne "${#name_provide_clash_config[@]}" ]; then
              log Error "Mismatch: subscription_url_clash (${#subscription_url_clash[@]}) != name_provide_clash_config (${#name_provide_clash_config[@]})"
              return 1
            fi
          
            urls=("${subscription_url_clash[@]}")
            cfgs=("${name_provide_clash_config[@]}")
          fi

          for i in "${!urls[@]}"; do
            sub_url="${urls[$i]}"
            clash_provide_config="${clash_provide_path}/${cfgs[$i]}"

            enhanced=false
            update_file_name="${clash_config}"
            if [ "${renew}" != "true" ]; then
              enhanced=true
              update_file_name="${update_file_name}.subscription"
            fi

            # token_url="${sub_url:0:25}*****"
            token_url=$(echo "$sub_url" | sed -E 's/(token=[^&]{6})[^&]*/\1*****/')
            log Debug "Downloading ${token_url} → ${update_file_name}"
            if upfile "${update_file_name}" "${sub_url}"; then
              log Info "${update_file_name} saved"

              if [ "${enhanced}" = "true" ]; then
                mkdir -p "$(dirname "${clash_provide_config}")"

                if ${yq} 'has("proxies")' "${update_file_name}" | grep -q "true"; then
                  ${yq} '.proxies' "${update_file_name}" >/dev/null 2>&1
                  ${yq} '.proxies' "${update_file_name}" > "${clash_provide_config}"
                  ${yq} -i '{"proxies": .}' "${clash_provide_config}"

                  if [ "${custom_rules_subs}" = "true" ]; then
                    if ${yq} '.rules' "${update_file_name}" >/dev/null; then
                      ${yq} '.rules' "${update_file_name}" > "${clash_provide_rules}"
                      ${yq} -i '{"rules": .}' "${clash_provide_rules}"
                      ${yq} -i 'del(.rules)' "${clash_config}"
                      cat "${clash_provide_rules}" >> "${clash_config}"
                    fi
                  fi

                  log Info "subscription success"
                  log Info "Update subscription $(date +"%F %R")"
                  [ -f "${update_file_name}.bak" ] && rm "${update_file_name}.bak"

                elif ${yq} '.. | select(tag == "!!str")' "${update_file_name}" | grep -qE "vless://|vmess://|ss://|hysteria2://|hysteria://|trojan://|tuic://|wireguard://|socks5://|http://|snell://|mieru://|anytls://"; then
                  mv "${update_file_name}" "${clash_provide_config}"
                elif grep -qE '^[A-Za-z0-9+/=[:space:]]+$' "$update_file_name"; then
                  if busybox base64 -d "$update_file_name" >/dev/null 2>&1; then
                    log Debug "File is valid Base64"
                    mv "${update_file_name}" "${clash_provide_config}"
                  else
                    log Error "File is not valid Base64"
                    return 1
                  fi
                else
                  log Error "${update_file_name} Unknown file format: cannot detect proxies, subscription URLs, or valid Base64"
                  return 1
                fi

              else
                if [ -f "${box_pid}" ]; then
                  kill -0 "$(<"${box_pid}" 2>/dev/null)" && \
                  $scripts_dir/box.service restart 2>/dev/null
                fi
                log Info "clash subscription update completed → $(date)"
                exit 1
              fi
            else
              log Error "update clash subscription failed → ${token_url}"
              return 1
            fi
          done
          log Info "All subscriptions updated → $(date)"
          return 0
        else
          log Warning "update subscription: $update_subscription"
          return 1
        fi
      else
        log Warning "clash subscription url is empty..."
        return 0
      fi
}

upkernel() {
  # su -c /data/adb/box/scripts/box.tool upkernel
  mkdir -p "${bin_dir}/backup"
  if [ -f "${bin_dir}/clash" ]; then
    cp "${bin_dir}/clash" "${bin_dir}/backup/clash.bak" >/dev/null 2>&1
  fi
  case $(uname -m) in
    "aarch64") arch="arm64-v8"; platform="android" ;;
    "armv7l"|"armv8l") arch="armv7"; platform="linux" ;;
    "i686") arch="386"; platform="linux" ;;
    "x86_64") arch="amd64"; platform="linux" ;;
    *) log Warning "Unsupported architecture: $(uname -m)" >/dev/null; exit 1 ;;
  esac
  file_kernel="clash-${arch}"

  download_link="https://github.com/MetaCubeX/mihomo/releases"
  log Info "Updating Clash (mihomo) kernel from ${download_link}"

  if [ "${mihomo_stable}" = "enable" ]; then
    log Info "Fetching latest stable version..."
    latest_version=$($rev1 "https://api.github.com/repos/MetaCubeX/mihomo/releases" \
      | grep "tag_name" | busybox grep -oE "v[0-9.]*" | head -1)
    if [ -z "${latest_version}" ]; then
      log Error "Failed to retrieve latest stable version."
      return 1
    fi
    tag="$latest_version"
    log Info "Latest stable version: ${tag}"
  else
    log Info "Fetching latest alpha (Prerelease) version..."
    if [ "$use_ghproxy" == true ]; then
      log Info "Using GHProxy mirror: ${url_ghproxy}"
      download_link="${url_ghproxy}/${download_link}"
    fi
    tag="Prerelease-Alpha"
    latest_version=$($rev1 "${download_link}/expanded_assets/${tag}" \
      | busybox grep -oE "alpha-[0-9a-z]+" | head -1)
    if [ -z "${latest_version}" ]; then
      log Error "Failed to retrieve latest alpha version."
      return 1
    fi
    log Info "Latest alpha version: ${latest_version}"
  fi

  filename="mihomo-${platform}-${arch}-${latest_version}"
  log Info "Preparing to download: ${filename}.gz"

  full_url="${download_link}/download/${tag}/${filename}.gz"
  log Info "Downloading from: ${full_url}"
  if upfile "${box_dir}/${file_kernel}.gz" "${full_url}"; then
    log Info "Download completed successfully: ${box_dir}/${file_kernel}.gz"
    log Info "Installing kernel..."
    xkernel
  else
    log Error "Failed to download mihomo binary."
    return 1
  fi
}

# Check and update kernel
xkernel() {
  gunzip_command="gunzip"
  if ! command -v gunzip >/dev/null; then
    gunzip_command="busybox gunzip"
    log Info "Using busybox gunzip"
  else
    log Info "Using system gunzip"
  fi

  mkdir -p "${bin_dir}/xclash" && \
  log Info "Creating directory: ${bin_dir}/xclash"

  log Info "Extracting kernel: ${box_dir}/${file_kernel}.gz"
  if ${gunzip_command} "${box_dir}/${file_kernel}.gz" >/dev/null; then
    log Info "Extraction successful: ${box_dir}/${file_kernel}"

    log Info "Moving kernel to ${bin_dir}/xclash/mihomo"
    if mv "${box_dir}/${file_kernel}" "${bin_dir}/xclash/mihomo"; then
      log Info "Kernel moved successfully."

      log Info "Creating symlink: ${bin_dir}/clash -> ${bin_dir}/xclash/mihomo"
      ln -sf "${bin_dir}/xclash/mihomo" "${bin_dir}/clash"

      if [ -f "${box_pid}" ]; then
        log Info "Restarting clash service..."
        restart_box
      else
        log Debug "clash does not need to be restarted."
      fi
    else
      log Error "Failed to move the extracted kernel."
    fi
  else
    log Error "Failed to extract kernel: ${box_dir}/${file_kernel}.gz"
  fi

  find "${box_dir}" -maxdepth 1 -type f -name "${file_kernel}.*" -delete >/dev/null
  chown ${box_user_group} ${bin_path}
  chmod 6755 ${bin_path}
}

# Check and update yacd
upxui() {
  # su -c /data/adb/box/scripts/box.tool upxui
  local xdashboard="clash/dashboard"
    file_dashboard="${box_dir}/${xdashboard}.zip"
    url="https://github.com/Zephyruso/zashboard/archive/gh-pages.zip"
    if [ "$use_ghproxy" == true ]; then
      url="${url_ghproxy}/${url}"
    fi
    dir_name="zashboard-gh-pages"
    log Debug "Download ${url}"

    if which curl >/dev/null; then
      rev2="curl -L --progress-bar --insecure ${url} -o"
    else
      rev2="busybox wget --no-check-certificate ${url} -O"
    fi

    if $rev2 "${file_dashboard}" >/dev/null; then
      log Info "Dashboard file downloaded: ${file_dashboard}"
    
      if [ ! -d "${box_dir}/${xdashboard}" ]; then
        log Info "Dashboard folder not exist, creating it"
        mkdir "${box_dir}/${xdashboard}"
      else
        log Info "Dashboard folder exists, cleaning old files"
        rm -rf "${box_dir}/${xdashboard}/"*
      fi
    
      if command -v unzip >/dev/null; then
        unzip_command="unzip"
        log Info "Using system unzip"
      else
        unzip_command="busybox unzip"
        log Info "Using busybox unzip"
      fi
    
      log Info "Extracting dashboard from ${file_dashboard}..."
      "${unzip_command}" -o "${file_dashboard}" "${dir_name}/*" -d "${box_dir}/${xdashboard}" >/dev/null
    
      log Info "Moving extracted files to ${box_dir}/${xdashboard}/"
      mv -f "${box_dir}/${xdashboard}/$dir_name"/* "${box_dir}/${xdashboard}/"
    
      log Info "Cleaning up temporary files"
      rm -f "${file_dashboard}"
      rm -rf "${box_dir}/${xdashboard}/${dir_name}"
    
      log Info "Dashboard update completed successfully"
    else
      log Error "Failed to download dashboard"
      return 1
    fi
    return 0
}

cgroup_blkio() {
  local pid_file="$1"
  local fallback_weight="${2:-900}"  # default weight jika pakai 'box'

  if [ -z "$pid_file" ] || [ ! -f "$pid_file" ]; then
    log Warning "PID file missing or invalid: $pid_file"
    return 1
  fi

  local PID=$(<"$pid_file" 2>/dev/null)
  if [ -z "$PID" ] || ! kill -0 "$PID" >/dev/null; then
    log Warning "Invalid or dead PID: $PID"
    return 1
  fi

  # Temukan blkio path
  if [ -z "$blkio_path" ]; then
    blkio_path=$(mount | busybox awk '/blkio/ {print $3}' | head -1)
    if [ -z "$blkio_path" ] || [ ! -d "$blkio_path" ]; then
      log Warning "blkio path not found"
      return 1
    fi
  fi

  # Pilih target group: foreground jika ada, jika tidak buat box
  local target
  if [ -d "${blkio_path}/foreground" ]; then
    target="${blkio_path}/foreground"
    log Info "Using existing blkio group: foreground"
  else
    target="${blkio_path}/box"
    mkdir -p "$target"
    echo "$fallback_weight" > "${target}/blkio.weight"
    log Info "Created blkio group: box with weight $fallback_weight"
  fi

  echo "$PID" > "${target}/cgroup.procs" \
    && log Info "Assigned PID $PID to $target"

  return 0
}

cgroup_memcg() {
  local pid_file="$1"
  local raw_limit="$2"

  if [ -z "$pid_file" ] || [ ! -f "$pid_file" ]; then
    log Warning "PID file missing or invalid: $pid_file"
    return 1
  fi

  if [ -z "$raw_limit" ]; then
    log Warning "memcg limit not specified"
    return 1
  fi

  local limit
  case "$raw_limit" in
    *[Mm])
      limit=$(( ${raw_limit%[Mm]} * 1024 * 1024 ))
      ;;
    *[Gg])
      limit=$(( ${raw_limit%[Gg]} * 1024 * 1024 * 1024 ))
      ;;
    *[Kk])
      limit=$(( ${raw_limit%[Kk]} * 1024 ))
      ;;
    *[0-9])
      limit=$raw_limit  # assume raw bytes
      ;;
    *)
      log Warning "Invalid memcg limit format: $raw_limit"
      return 1
      ;;
  esac

  local PID
  PID=$(<"$pid_file" 2>/dev/null)
  if [ -z "$PID" ] || ! kill -0 "$PID" >/dev/null; then
    log Warning "Invalid or dead PID: $PID"
    return 1
  fi

  # Deteksi memcg_path jika belum diset
  if [ -z "$memcg_path" ]; then
    memcg_path=$(mount | grep cgroup | busybox awk '/memory/{print $3}' | head -1)
    if [ -z "$memcg_path" ] || [ ! -d "$memcg_path" ]; then
      log Warning "memcg path could not be determined"
      return 1
    fi
  fi

  local name="clash"
  local target="${memcg_path}/${name}"
  mkdir -p "$target"

  echo "$limit" > "${target}/memory.limit_in_bytes" \
    && log Info "Set memory limit for $name: ${limit} bytes"

  echo "$PID" > "${target}/cgroup.procs" \
    && log Info "Assigned PID $PID to ${target}"

  return 0
}

cgroup_cpuset() {
  local pid_file="${1}"
  local cores="${2}"

  if [ -z "${pid_file}" ] || [ ! -f "${pid_file}" ]; then
    log Warning "Missing or invalid PID file: ${pid_file}"
    return 1
  fi

  local PID
  PID=$(<"${pid_file}" 2>/dev/null)
  if [ -z "$PID" ] || ! kill -0 "$PID" >/dev/null; then
    log Warning "PID $PID from ${pid_file} is not valid or not running"
    return 1
  fi

  # Deteksi jumlah core jika cores belum ditentukan
  if [ -z "${cores}" ]; then
    local total_core
    total_core=$(nproc --all 2>/dev/null)
    if [ -z "$total_core" ] || [ "$total_core" -le 0 ]; then
      log Warning "Failed to detect CPU cores"
      return 1
    fi
    cores="0-$((total_core - 1))"
  fi

  # Deteksi cpuset_path
  if [ -z "${cpuset_path}" ]; then
    cpuset_path=$(mount | grep cgroup | busybox awk '/cpuset/{print $3}' | head -1)
    if [ -z "${cpuset_path}" ] || [ ! -d "${cpuset_path}" ]; then
      log Warning "cpuset path not found"
      return 1
    fi
  fi

  local cpuset_target="${cpuset_path}/foreground"
  if [ ! -d "${cpuset_target}" ]; then
    cpuset_target="${cpuset_path}/top-app"
  elif [ ! -d "${cpuset_target}" ]; then
    cpuset_target="${cpuset_path}/apps"
    [ ! -d "${cpuset_target}" ] && log Warning "cpuset target not found" && return 1
  fi

  echo "${cores}" > "${cpuset_target}/cpus"
  echo "0" > "${cpuset_target}/mems"

  echo "${PID}" > "${cpuset_target}/cgroup.procs" \
    && log Info "Assigned PID $PID to ${cpuset_target} with CPU cores [$cores]"

  return 0
}

ip_port=$(busybox awk '/external-controller:/ {print $2}' "${clash_config}")
secret=""

webroot() {
path_webroot="/data/adb/modules/box_for_root/webroot/index.html"
  echo -e '
  <!DOCTYPE html>
  <script>
      document.location = 'http://127.0.0.1:9090/ui/'
  </script>
  </html>
  ' > $path_webroot
    # external-controller is a bind address (often 0.0.0.0:9090), which is not
    # a connectable host in browsers/WebViews; rewrite wildcards to loopback
    webroot_ip_port=$(echo "$ip_port" | sed 's/^0\.0\.0\.0/127.0.0.1/; s/^\[::\]/127.0.0.1/')
    sed -i "s#document\.location =.*#document.location = 'http://$webroot_ip_port/ui/'#" $path_webroot
}

bond0() {
  # Menonaktifkan mode low latency untuk TCP
  sysctl -w net.ipv4.tcp_low_latency=0 >/dev/null 2>&1
  log Debug "tcp low latency: 0"

  # Mengatur panjang antrian transmisi (txqueuelen) menjadi 3000 untuk semua interface wireless (wlan*)
  for dev in /sys/class/net/wlan*; do ip link set dev $(basename $dev) txqueuelen 3000; done
  log Debug "wlan* txqueuelen: 3000"

  # Mengatur panjang antrian transmisi (txqueuelen) menjadi 1000 untuk semua interface rmnet_data*
  for txqueuelen in /sys/class/net/rmnet_data*; do txqueuelen_name=$(basename $txqueuelen); ip link set dev $txqueuelen_name txqueuelen 1000; done
  log Debug "rmnet_data* txqueuelen: 1000"

  # Mengatur MTU (Maximum Transmission Unit) menjadi 1500 untuk semua interface rmnet_data*
  for mtu in /sys/class/net/rmnet_data*; do mtu_name=$(basename $mtu); ip link set dev $mtu_name mtu 1500; done
  log Debug "rmnet_data* mtu: 1500"
}

bond1() {
  # Mengaktifkan mode low latency untuk TCP
  sysctl -w net.ipv4.tcp_low_latency=1 >/dev/null 2>&1
  log Debug "tcp low latency: 1"

  # Mengatur panjang antrian transmisi (txqueuelen) menjadi 4000 untuk semua interface wireless (wlan*)
  for dev in /sys/class/net/wlan*; do ip link set dev $(basename $dev) txqueuelen 4000; done
  log Debug "wlan* txqueuelen: 4000"

  # Mengatur panjang antrian transmisi (txqueuelen) menjadi 2000 untuk semua interface rmnet_data*
  for txqueuelen in /sys/class/net/rmnet_data*; do txqueuelen_name=$(basename $txqueuelen); ip link set dev $txqueuelen_name txqueuelen 2000; done
  log Debug "rmnet_data* txqueuelen: 2000"

  # Mengatur MTU (Maximum Transmission Unit) menjadi 9000 untuk semua interface rmnet_data*
  for mtu in /sys/class/net/rmnet_data*; do mtu_name=$(basename $mtu); ip link set dev $mtu_name mtu 9000; done
  log Debug "rmnet_data* mtu: 9000"
}

case "$1" in
  check)
    check
    ;;
  memcg|cpuset|blkio)
    case "$1" in
      memcg)
        memcg_path=""
        cgroup_memcg "${box_pid}" ${memcg_limit}
        ;;
      cpuset)
        cpuset_path=""
        cgroup_cpuset "${box_pid}" ${allow_cpu}
        ;;
      blkio)
        blkio_path=""
        cgroup_blkio "${box_pid}" "${weight}"
        ;;
    esac
    ;;
  bond0|bond1)
    $1
    ;;
  geosub)
    upgeox
    upsubs
    if [ -f "${box_pid}" ]; then
      kill -0 "$(<"${box_pid}" 2>/dev/null)" && reload
    fi
    ;;
  geox|subs)
    if [ "$1" = "geox" ]; then
      upgeox
    else
      upsubs
    fi
    if [ -f "${box_pid}" ]; then
      kill -0 "$(<"${box_pid}" 2>/dev/null)" && reload
    fi
    ;;
  upkernel)
    upkernel
    ;;
  upxui)
    upxui
    ;;
  upyq|upcurl)
    $1
    ;;
  reload)
    reload
    ;;
  webroot)
    webroot
    ;;
  all)
    update_geo="true"
    upkernel
    upgeox
    upsubs
    upxui
    ;;
  help|-h|--help|"")
    echo "Usage: $0 <command>"
    echo
    echo "Commands:"
    echo "  check       - Check Configuration"
    echo "  memcg       - Apply memory cgroup limit to process"
    echo "  cpuset      - Apply CPU core affinity to process"
    echo "  blkio       - Apply I/O weight limit to process"
    echo "  bond0|bond1 - Run bonding configuration functions"
    echo "  geosub      - Update both subscription and GeoX files, then reload if running"
    echo "  geox        - Update GeoX database, then reload if running"
    echo "  subs        - Update clash subscription, then reload if running"
    echo "  upkernel    - Update kernel-related components"
    echo "  upxui       - Update XUI panel"
    echo "  upyq        - Update yq binary"
    echo "  upcurl      - Update curl binary"
    echo "  reload      - Reload running service configuration"
    echo "  webroot     - Update/rebuild webroot files"
    echo "  all         - Run all update commands in sequence"
    echo
    echo "Example:"
    echo "  $0 check"
    ;;
  *)
    echo "${red}$0 $1 not found${normal}"
    echo "Run '$0 help' for usage."
    ;;
esac