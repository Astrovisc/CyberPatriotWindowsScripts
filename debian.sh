#!/bin/bash
# =============================================================================
# CyberPatriot Debian Script
# Originally created by Nathan Pan, Career and Technology Center, Frederick, MD
# (Ubuntu version, last modified Tuesday, August 24th, 2021).
# Adapted for Debian 10 (buster) through 13 (trixie).
#
# Run as:  sudo ./debian.sh      (or as root: su -  then ./debian.sh)
# =============================================================================

export DEBIAN_FRONTEND=noninteractive
APT_OPTS=(-y -qq -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef)

# Directories searched for prohibited files (the whole filesystem is mostly
# package-owned noise). Add "/" here if you want a full-disk search.
SEARCH_ROOTS_ALL=(/home /root /srv /opt /media /mnt /tmp /var/tmp /var/www /usr/local)

# Default password used for all accounts (single quotes so nothing expands).
DEFAULT_PW='H=Fmcqz3M]}&rfC$F>b)'

####################################HELPERS####################################

section() { echo; echo "================ $1 ================"; }
loghead() { echo -e "\n*************** $1 ***************" >> "$LOG"; }

# ask_yn "question"  -> returns 0 for yes, 1 for no (re-asks on bad input)
ask_yn() {
	local a
	while true; do
		read -rp "$1 (yes/no): " a
		case "${a,,}" in
			y|yes) return 0 ;;
			n|no)  return 1 ;;
			*) echo "Please answer yes or no." ;;
		esac
	done
}
# ask_var VARNAME "question" -> sets VARNAME to 1 (yes) or 0 (no)
ask_var() { if ask_yn "$2"; then printf -v "$1" '%s' 1; else printf -v "$1" '%s' 0; fi; }

# bk file...  -> copy files into the backups folder (path encoded in the name)
bk() {
	local f
	for f in "$@"; do
		[ -e "$f" ] && cp -a "$f" "$BACKUP/$(echo "${f#/}" | tr '/' '_')"
	done
}

pkg_installed() { dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q "install ok installed"; }
pkg_available() { apt-cache policy "$1" 2>/dev/null | awk '/Candidate:/ {print $2}' | grep -vq '(none)'; }

# apt_install pkg...  -> installs each package separately; skips unavailable ones
apt_install() {
	local p
	for p in "$@"; do
		pkg_installed "$p" && continue
		if pkg_available "$p"; then
			if apt-get "${APT_OPTS[@]}" install "$p" >>"$LOG" 2>&1; then echo "  installed $p"; else echo "  FAILED to install $p (see Script.log)"; fi
		else
			echo "  $p is not available in the configured repositories; skipped"
		fi
	done
}

# apt_purge name-or-glob...  -> purges only packages that are actually installed
apt_purge() {
	local pat found p
	for pat in "$@"; do
		found=$(dpkg-query -W -f='${Package} ${Status}\n' "$pat" 2>/dev/null | awk '$NF=="installed" {print $1}')
		for p in $found; do
			if apt-get "${APT_OPTS[@]}" purge "$p" >>"$LOG" 2>&1; then echo "  purged $p"; else echo "  FAILED to purge $p"; fi
		done
	done
}

# fw_set allow|deny port[/proto]...
fw_set() {
	local action=$1 p
	shift
	for p in "$@"; do ufw "$action" "$p" >/dev/null 2>&1; done
}

# conf_set file key value [separator]  -> replace/append an active "key<sep>value" line
conf_set() {
	local f=$1 k=$2 v=$3 s="${4:-=}"
	[ -f "$f" ] || touch "$f"
	sed -i -E "/^[[:space:]]*${k}[[:space:]]*(=|[[:space:]])/d" "$f"
	printf '%s%s%s\n' "$k" "$s" "$v" >> "$f"
}

# sshd_set key value -> put the directive at the very top of sshd_config
sshd_set() {
	sed -i -E "/^[[:space:]]*$1[[:space:]]/d" /etc/ssh/sshd_config
	sed -i "1i $1 $2" /etc/ssh/sshd_config
}

# find_by_ext "Title" ext... -> list files with those extensions into the log
find_by_ext() {
	local title=$1 e
	shift
	local args=()
	for e in "$@"; do
		[ ${#args[@]} -gt 0 ] && args+=(-o)
		args+=(-iname "*.$e")
	done
	loghead "$title"
	find "${SEARCH_ROOTS[@]}" -type f \( "${args[@]}" \) -print 2>/dev/null >> "$LOG"
	echo "$title listed in Script.log."
}

# find_all find-expression... -> search the whole filesystem (minus /proc /sys /dev /run)
find_all() {
	find / \( -path /proc -o -path /sys -o -path /dev -o -path /run \) -prune -o "$@" -print 2>/dev/null >> "$LOG"
}

set_password() { printf '%s:%s\n' "$1" "$PW" | chpasswd; }

ADMIN_GROUPS=(sudo adm lpadmin sambashare)
make_admin() {
	local g
	for g in "${ADMIN_GROUPS[@]}"; do
		getent group "$g" >/dev/null && gpasswd -a "$1" "$g" >/dev/null 2>&1
	done
}
make_standard() {
	local g
	for g in "${ADMIN_GROUPS[@]}" root; do
		getent group "$g" >/dev/null && gpasswd -d "$1" "$g" >/dev/null 2>&1
	done
}

####################################PRELIMINARY CHECKS####################################

clear
echo "CyberPatriot Debian Script"
echo "Originally created by Nathan Pan, Career and Technology Center, Frederick, MD, USA"
echo "Adapted for Debian 10 (buster) through 13 (trixie)"

if [ "$(id -u)" -ne 0 ]; then
	echo "Script is not being run as root."
	echo "Run as: 'sudo ./debian.sh'."
	exit 1
fi
echo "Script is being run as root."

if [ -r /etc/os-release ]; then . /etc/os-release; fi
ID="${ID:-unknown}"
CODENAME="${VERSION_CODENAME:-}"
if [ -z "$CODENAME" ]; then
	case "${VERSION_ID:-}" in
		9) CODENAME=stretch ;; 10) CODENAME=buster ;; 11) CODENAME=bullseye ;;
		12) CODENAME=bookworm ;; 13) CODENAME=trixie ;;
	esac
fi
echo "Detected: ${PRETTY_NAME:-unknown} (codename: ${CODENAME:-unknown})"
if [ "$ID" != "debian" ]; then
	echo "WARNING: this is not plain Debian (ID=$ID). Most steps will work, but apt sources will not be rewritten."
	ask_yn "Continue anyway?" || exit 1
fi

# Which account's Desktop gets the logs/backups
REAL_USER="${SUDO_USER:-}"
if [ -z "$REAL_USER" ] || [ "$REAL_USER" = "root" ]; then
	DEFAULT_USER=$(awk -F: '$3>=1000 && $3<60000 {print $1; exit}' /etc/passwd)
	read -rp "Which user account are you using? Logs go on that user's Desktop [${DEFAULT_USER:-root}]: " REAL_USER
	REAL_USER="${REAL_USER:-${DEFAULT_USER:-root}}"
fi
if ! id "$REAL_USER" >/dev/null 2>&1; then
	echo "User '$REAL_USER' does not exist."
	exit 1
fi
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
REAL_GROUP=$(id -gn "$REAL_USER")
DESKTOP="$REAL_HOME/Desktop"
LOG="$DESKTOP/Script.log"
BACKUP="$DESKTOP/backups"
LOGS="$DESKTOP/logs"
mkdir -p "$BACKUP" "$LOGS"
: > "$LOG"
echo "Working user: $REAL_USER   Desktop: $DESKTOP"

ED="${EDITOR:-nano}"
command -v "$ED" >/dev/null 2>&1 || ED=vi

SEARCH_ROOTS=()
for d in "${SEARCH_ROOTS_ALL[@]}"; do [ -d "$d" ] && SEARCH_ROOTS+=("$d"); done

####################################PASSWORD FILE####################################

section "PASSWORD FILE"
echo "The script contains a secure password that will be used for all accounts."
if ask_yn "Would you like to make a custom password instead?"; then
	PW=""
	while [ -z "$PW" ]; do read -rp "Password: " PW; done
	echo "Password has been set as '$PW'."
else
	PW="$DEFAULT_PW"
	echo "Password has been set as '$PW'."
fi
printf '%s\n' "$PW" > "$DESKTOP/Password.txt"
chown "$REAL_USER:$REAL_GROUP" "$DESKTOP/Password.txt"
chmod 600 "$DESKTOP/Password.txt"
echo "Password file is on the Desktop. Copy the password from the file."

####################################BACKUPS####################################

section "BACKUPS"
cp -a /etc/group /etc/passwd "$BACKUP/"
tar -czf "$BACKUP/etc-full-backup.tar.gz" /etc 2>/dev/null
echo "Backups folder created on the Desktop. /etc/group, /etc/passwd and a full /etc archive were backed up."

####################################APT SOURCES AND BASE PACKAGES####################################

section "APT SOURCES"
setup_apt_sources() {
	if [ "$ID" != "debian" ]; then echo "Not Debian: leaving apt sources alone."; return; fi
	if [ -e /etc/apt/sources.list.d/debian.sources ]; then
		echo "deb822-style sources found (debian.sources): leaving apt sources alone. Verify them manually."
		loghead "apt sources (deb822) - verify"
		cat /etc/apt/sources.list.d/debian.sources >> "$LOG"
		return
	fi
	local mirror="http://deb.debian.org/debian"
	local secmirror="http://security.debian.org/debian-security"
	local comps="main contrib non-free" sec
	case "$CODENAME" in
		stretch|buster)
			mirror="http://archive.debian.org/debian"
			secmirror="http://archive.debian.org/debian-security"
			sec="$CODENAME/updates"
			echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99archive-no-valid-until
			;;
		bullseye)
			sec="bullseye-security"
			;;
		bookworm|trixie)
			sec="$CODENAME-security"
			comps="main contrib non-free non-free-firmware"
			;;
		*)
			echo "Unrecognized Debian release '${CODENAME:-unknown}': leaving apt sources alone."
			return
			;;
	esac
	bk /etc/apt/sources.list
	{
		echo "deb $mirror $CODENAME $comps"
		echo "deb $mirror $CODENAME-updates $comps"
		echo "deb $secmirror $sec $comps"
	} > /etc/apt/sources.list
	chmod 644 /etc/apt/sources.list
	echo "Apt repositories have been set for Debian $CODENAME (no -proposed or backports)."
	echo "If 'apt update' reports 404 errors for $CODENAME, that release may have moved to archive.debian.org."
	if ls /etc/apt/sources.list.d/*.list >/dev/null 2>&1; then
		loghead "Extra apt source files in /etc/apt/sources.list.d (check for anything unexpected)"
		ls -la /etc/apt/sources.list.d >> "$LOG"
	fi
}
setup_apt_sources
apt-get -qq update >>"$LOG" 2>&1
apt-get "${APT_OPTS[@]}" -f install >>"$LOG" 2>&1
echo "Installing base tools (sudo, ufw)..."
apt_install sudo ufw

####################################USERS####################################

section "USERS"
DETECTED=$(awk -F: '$3>=1000 && $3<60000 {print $1}' /etc/passwd | grep -vx "$REAL_USER" | tr '\n' ' ')
echo "Regular user accounts found (excluding $REAL_USER): ${DETECTED:-none}"
read -rp "Press enter to review this list, or type the account names to review (space separated): " ans
if [ -n "$ans" ]; then read -ra users <<< "$ans"; else read -ra users <<< "$DETECTED"; fi

for u in "${users[@]}"; do
	echo
	if ! id "$u" >/dev/null 2>&1; then echo "$u does not exist; skipping."; continue; fi
	echo "---- $u ----"
	id "$u"
	if ask_yn "Delete $u?"; then
		userdel -rf "$u" 2>>"$LOG"
		echo "$u has been deleted."
	else
		if ask_yn "Make $u an administrator?"; then
			make_admin "$u"
			echo "$u has been made an administrator."
		else
			make_standard "$u"
			echo "$u has been made a standard user."
		fi
		set_password "$u"
		echo "$u has been given the password '$PW'."
		chage -M 30 -m 3 -W 7 "$u"
		echo "$u's password has been given a maximum age of 30 days, minimum of 3 days, and warning of 7 days."
	fi
done

echo
read -rp "Type user account names of users you want to ADD (space separated, blank for none): " ans
read -ra usersNew <<< "$ans"
for u in "${usersNew[@]}"; do
	if id "$u" >/dev/null 2>&1; then echo "$u already exists; skipping."; continue; fi
	adduser --disabled-password --gecos "" "$u" >>"$LOG" 2>&1
	set_password "$u"
	echo "A user account for $u has been created with the password '$PW'."
	if ask_yn "Make $u an administrator?"; then
		make_admin "$u"
		echo "$u has been made an administrator."
	else
		echo "$u has been made a standard user."
	fi
	chage -M 30 -m 3 -W 7 "$u"
done

loghead "User folders in /home (check for folders that do not belong to any user)"
ls -a /home >> "$LOG"
loghead "Members of admin groups"
getent group sudo adm lpadmin sambashare root >> "$LOG"
loghead "Accounts other than root with UID 0 (should be none)"
awk -F: '$3==0 && $1!="root" {print $1}' /etc/passwd >> "$LOG"
loghead "Accounts with an EMPTY password (should be none)"
awk -F: '($2=="") {print $1}' /etc/shadow >> "$LOG"
loghead "Files in /etc/sudoers.d (check for users that should not be administrators)"
ls -la /etc/sudoers.d >> "$LOG"
loghead "Active aliases in shell startup files (check for anything suspicious)"
grep -n '^[[:space:]]*alias ' /etc/bash.bashrc /etc/profile /etc/profile.d/* "$REAL_HOME"/.bashrc "$REAL_HOME"/.bash_aliases "$REAL_HOME"/.profile /root/.bashrc >> "$LOG" 2>/dev/null
echo "Check Script.log for stray /home folders, /etc/sudoers.d files, empty passwords, UID 0 accounts and aliases."

section "SUDOERS"
bk /etc/sudoers
cp -a /etc/sudoers.d "$BACKUP/sudoers.d" 2>/dev/null
SUDO_HITS=$(grep -rlE '!authenticate|NOPASSWD' /etc/sudoers /etc/sudoers.d 2>/dev/null)
if [ -n "$SUDO_HITS" ]; then
	echo "'!authenticate' or 'NOPASSWD' found in:"
	grep -rnE '!authenticate|NOPASSWD' /etc/sudoers /etc/sudoers.d 2>/dev/null | tee -a "$LOG"
	echo "Remove every instance of '!authenticate' and 'NOPASSWD' (visudo checks syntax). Opening with $ED..."
	for f in $SUDO_HITS; do
		read -rp "Press enter to edit $f..." _
		EDITOR="$ED" visudo -f "$f"
	done
else
	echo "No '!authenticate' or 'NOPASSWD' entries found."
fi

section "ROOT ACCOUNT"
if [ "$REAL_USER" != "root" ] && pkg_installed sudo && id -nG "$REAL_USER" | tr ' ' '\n' | grep -qx sudo; then
	passwd -l root >/dev/null
	usermod -s /usr/sbin/nologin root
	echo "Root account has been locked and set to nologin. Undo with: usermod -U root; usermod -s /bin/bash root"
else
	echo "SKIPPED locking root: '$REAL_USER' is not confirmed to be in the sudo group (you could be locked out)."
fi
if [ "$(awk -F: '$3==0' /etc/passwd | wc -l)" -gt 1 ]; then
	echo "WARNING: more than one account has UID 0. Fix /etc/passwd (see Script.log)."
	read -rp "Press enter to continue..." _
else
	echo "UID 0 is correctly set to root only."
fi

####################################FILE PERMISSIONS####################################

section "FILE PERMISSIONS"
for h in /home/* /root; do [ -f "$h/.bash_history" ] && chmod 600 "$h/.bash_history"; done
echo "Bash history file permissions set."
# Debian default for shadow is 0640 root:shadow. unix_chkpwd is setgid shadow and needs
# group read, so 0600 would break screen-lock and su password checks for normal users.
chown root:shadow /etc/shadow /etc/gshadow
chmod 640 /etc/shadow /etc/gshadow
echo "File permissions on shadow and gshadow set (640 root:shadow, the Debian default)."
chmod 644 /etc/passwd /etc/group
echo "File permissions on passwd and group set."
if ! grep -q '^\* hard core' /etc/security/limits.conf; then echo '* hard core 0' >> /etc/security/limits.conf; fi
echo "Core dumps disabled in limits.conf."

####################################FIREWALL/NETWORK SECURITY####################################

section "FIREWALL"
ufw --force reset >/dev/null 2>&1
ufw default deny incoming >/dev/null 2>&1
ufw default allow outgoing >/dev/null 2>&1
ufw logging on >/dev/null 2>&1
fw_set deny 1337 2049 111 23 515 7100 6000:6009/tcp
ufw --force enable >/dev/null 2>&1
echo "Firewall reset and enabled (default deny incoming). Ports 1337, 2049, 111, 23, 515, 7100 and 6000-6009 blocked."
echo "Service rules are added below. (The raw iptables rules from the Ubuntu script were dropped: Debian uses nftables"
echo "underneath, rules did not persist, and they hardcoded interface eth0. ufw plus sysctl covers the same ground.)"

bk /etc/hosts /etc/host.conf
HN=$(hostname)
cat > /etc/hosts <<EOF
127.0.0.1 localhost
127.0.1.1 $HN
::1 localhost ip6-localhost ip6-loopback
ff02::1 ip6-allnodes
ff02::2 ip6-allrouters
EOF
chmod 644 /etc/hosts
echo "HOSTS file has been set to Debian defaults."
printf '# The "order" line is only used by old versions of the C library.\norder hosts,bind\nmulti on\n' > /etc/host.conf
chmod 644 /etc/host.conf
echo "host.conf has been set to defaults."

####################################LOCAL POLICY CONFIGURATIONS####################################

section "DISPLAY MANAGER"
DM_PATH=$(cat /etc/X11/default-display-manager 2>/dev/null)
DM=$(basename "${DM_PATH:-none}")
echo "Display manager: $DM"
case "$DM" in
	gdm3)
		bk /etc/gdm3/daemon.conf /etc/gdm3/greeter.dconf-defaults
		[ -f /etc/gdm3/daemon.conf ] || touch /etc/gdm3/daemon.conf
		grep -q '^\[daemon\]' /etc/gdm3/daemon.conf || echo '[daemon]' >> /etc/gdm3/daemon.conf
		sed -i -E '/^[[:space:]]*(AutomaticLoginEnable|AutomaticLogin|TimedLoginEnable|TimedLogin|TimedLoginDelay)[[:space:]]*=/d' /etc/gdm3/daemon.conf
		sed -i '/^\[daemon\]/a AutomaticLoginEnable=false\nTimedLoginEnable=false' /etc/gdm3/daemon.conf
		[ -f /etc/gdm3/greeter.dconf-defaults ] && sed -i -E 's/^#[[:space:]]*(disable-user-list=true)/\1/' /etc/gdm3/greeter.dconf-defaults
		echo "GDM3: automatic/timed login disabled, user list hidden on the login screen."
		;;
	lightdm)
		bk /etc/lightdm/lightdm.conf
		cat > /etc/lightdm/lightdm.conf <<'EOF'
[Seat:*]
allow-guest=false
greeter-hide-users=true
greeter-show-manual-login=true
autologin-user=

[SeatDefaults]
allow-guest=false
greeter-hide-users=true
greeter-show-manual-login=true
EOF
		chmod 644 /etc/lightdm/lightdm.conf
		loghead "LightDM autologin settings in lightdm.conf.d (check for overrides)"
		grep -rn -i 'autologin\|allow-guest' /etc/lightdm/lightdm.conf.d >> "$LOG" 2>/dev/null
		echo "LightDM has been secured."
		;;
	sddm)
		mkdir -p /etc/sddm.conf.d
		printf '[Autologin]\nUser=\nSession=\n' > /etc/sddm.conf.d/99-cyberpatriot.conf
		loghead "SDDM autologin settings (check for overrides)"
		grep -rn -i 'autologin' /etc/sddm.conf /etc/sddm.conf.d >> "$LOG" 2>/dev/null
		echo "SDDM: autologin disabled."
		;;
	*)
		echo "No supported display manager detected; check login/guest settings manually."
		;;
esac

if [ -f /etc/default/irqbalance ]; then
	bk /etc/default/irqbalance
	conf_set /etc/default/irqbalance ENABLED '"0"'
	conf_set /etc/default/irqbalance ONESHOT '"0"'
	echo "IRQ Balance has been disabled."
fi

section "SYSCTL"
bk /etc/sysctl.conf
cat > /etc/sysctl.d/99-cyberpatriot.conf <<'EOF'
# Controls IP packet forwarding
net.ipv4.ip_forward = 0

# IP Spoofing protection
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1

# Ignore ICMP broadcast requests
net.ipv4.icmp_echo_ignore_broadcasts = 1

# Disable source packet routing
net.ipv4.conf.all.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv6.conf.default.accept_source_route = 0

# Ignore send redirects
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0

# Block SYN attacks
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_max_syn_backlog = 2048
net.ipv4.tcp_synack_retries = 2
net.ipv4.tcp_syn_retries = 5

# Log Martians
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1

# Ignore ICMP redirects
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.default.secure_redirects = 0

# Ignore directed pings
net.ipv4.icmp_echo_ignore_all = 1

# IPv6 router advertisement hardening (this is a host, not a router)
net.ipv6.conf.default.router_solicitations = 0
net.ipv6.conf.default.accept_ra_rtr_pref = 0
net.ipv6.conf.default.accept_ra_pinfo = 0
net.ipv6.conf.default.accept_ra_defrtr = 0
net.ipv6.conf.default.autoconf = 0
net.ipv6.conf.default.dad_transmits = 0
net.ipv6.conf.default.max_addresses = 1

# Other
fs.suid_dumpable = 0
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
kernel.randomize_va_space = 2
kernel.sysrq = 0
kernel.core_uses_pid = 1
kernel.dmesg_restrict = 1
kernel.kptr_restrict = 2
net.ipv4.tcp_rfc1337 = 1
net.ipv4.tcp_timestamps = 0
EOF
# Some scoring engines look at /etc/sysctl.conf, so mirror the settings there too.
cp /etc/sysctl.d/99-cyberpatriot.conf /etc/sysctl.conf
sysctl --system >/dev/null 2>&1
echo "Sysctl has been configured (/etc/sysctl.d/99-cyberpatriot.conf, mirrored to /etc/sysctl.conf)."
echo "(Removed from the Ubuntu list: kernel.exec-shield, which no longer exists in current kernels.)"

systemctl mask ctrl-alt-del.target >/dev/null 2>&1
systemctl daemon-reload
echo "Reboot using Ctrl-Alt-Delete has been disabled."

if ! grep -qE '^[^#]*[[:space:]]/dev/shm[[:space:]]' /etc/fstab; then
	bk /etc/fstab
	echo "tmpfs /dev/shm tmpfs defaults,noexec,nosuid,nodev 0 0" >> /etc/fstab
fi
mount -o remount,noexec,nosuid,nodev /dev/shm 2>>"$LOG"
echo "/dev/shm has been secured (noexec, nosuid, nodev) via /etc/fstab."

####################################SERVICES####################################

section "SERVICES"
echo "Answer all questions with 'yes' or 'no'"
ask_var NEED_SAMBA  "Does this machine need Samba?"
ask_var NEED_FTP    "Does this machine need FTP?"
ask_var NEED_SSH    "Does this machine need SSH?"
ask_var NEED_TELNET "Does this machine need Telnet?"
ask_var NEED_MAIL   "Does this machine need Mail?"
ask_var NEED_PRINT  "Does this machine need Printing?"
ask_var NEED_DB     "Does this machine need MySQL/MariaDB?"
ask_var NEED_HTTP   "Will this machine be a Web Server?"
ask_var NEED_DNS    "Does this machine need DNS?"
ask_var NEED_RDP    "Does this machine need remote desktop capabilities?"
ask_var ALLOW_MEDIA "Does this machine allow media files?"
ask_var DISABLE_IPV6 "Disable IPv6?"

if [ "$DISABLE_IPV6" = 1 ]; then
	cat > /etc/sysctl.d/99-cyberpatriot-ipv6.conf <<'EOF'
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1
EOF
	cat /etc/sysctl.d/99-cyberpatriot-ipv6.conf >> /etc/sysctl.conf
	sysctl --system >/dev/null 2>&1
	echo "IPv6 has been disabled."
fi

##### Samba #####
section "Samba"
if [ "$NEED_SAMBA" = 0 ]; then
	fw_set deny 137/udp 138/udp 139/tcp 445/tcp
	systemctl disable --now smbd nmbd >/dev/null 2>&1
	apt_purge samba samba-common samba-common-bin 'samba-*' samba4
	echo "NetBIOS and SMB ports have been denied. Samba has been removed."
else
	fw_set allow 137/udp 138/udp 139/tcp 445/tcp
	apt_install samba
	if [ -f /etc/samba/smb.conf ]; then
		bk /etc/samba/smb.conf
		for kv in "usershare allow guests = no" "map to guest = never" "restrict anonymous = 2"; do
			k=${kv%% =*}
			sed -i -E "/^[[:space:]]*${k}[[:space:]]*=/d" /etc/samba/smb.conf
			sed -i "/^\[global\]/a $kv" /etc/samba/smb.conf
		done
		read -rp "Samba user account names (space separated): " ans
		read -ra usersSMB <<< "$ans"
		for u in "${usersSMB[@]}"; do
			if id "$u" >/dev/null 2>&1; then
				printf '%s\n%s\n' "$PW" "$PW" | smbpasswd -s -a "$u" >/dev/null
				echo "$u has been given the password '$PW' for Samba."
			else
				echo "$u is not a system user; skipped."
			fi
		done
		testparm -s >/dev/null 2>&1 || echo "WARNING: testparm reports a problem in smb.conf."
		systemctl restart smbd nmbd >/dev/null 2>&1
	fi
	echo "Samba ports allowed. Guests disabled, anonymous access restricted."
fi
echo "Samba is complete."

##### FTP #####
section "FTP"
if [ "$NEED_FTP" = 0 ]; then
	fw_set deny 20/tcp 21/tcp 989/tcp 990/tcp
	systemctl disable --now vsftpd proftpd pure-ftpd >/dev/null 2>&1
	apt_purge 'proftpd*' 'pure-ftpd*' vsftpd
	echo "FTP servers have been removed. FTP ports have been denied."
else
	fw_set allow 20/tcp 21/tcp 989/tcp 990/tcp
	if pkg_installed vsftpd && [ -f /etc/vsftpd.conf ]; then
		bk /etc/vsftpd.conf
		conf_set /etc/vsftpd.conf anonymous_enable NO
		echo "vsftpd: anonymous login disabled."
		if ask_yn "Open /etc/vsftpd.conf in $ED to review it?"; then "$ED" /etc/vsftpd.conf; fi
		systemctl restart vsftpd >/dev/null 2>&1
	else
		echo "vsftpd is not installed; configure your FTP server manually."
	fi
	echo "FTP ports have been allowed on the firewall."
fi
echo "FTP is complete."

##### SSH #####
section "SSH"
if [ "$NEED_SSH" = 0 ]; then
	fw_set deny 22/tcp
	systemctl disable --now ssh sshd >/dev/null 2>&1
	apt_purge openssh-server
	echo "SSH port has been denied. OpenSSH server has been removed."
else
	apt_install openssh-server
	read -rp "SSH port [22]: " SSH_PORT
	SSH_PORT="${SSH_PORT:-22}"
	case "$SSH_PORT" in ''|*[!0-9]*) echo "Invalid port; using 22."; SSH_PORT=22 ;; esac
	read -rp "Users allowed to SSH (space separated, blank = do not restrict): " usersSSH
	NO_PWAUTH=0
	if ask_yn "Disable SSH password logins (key-only)? Say yes ONLY if keys are already installed"; then NO_PWAUTH=1; fi
	bk /etc/ssh/sshd_config
	sshd_set Port "$SSH_PORT"
	sshd_set PermitRootLogin no
	sshd_set PermitEmptyPasswords no
	sshd_set X11Forwarding no
	sshd_set MaxAuthTries 4
	sshd_set LoginGraceTime 60
	sshd_set IgnoreRhosts yes
	sshd_set HostbasedAuthentication no
	sshd_set LogLevel VERBOSE
	sshd_set ClientAliveInterval 300
	sshd_set ClientAliveCountMax 2
	sshd_set AllowTcpForwarding no
	sshd_set PermitUserEnvironment no
	sshd_set UsePAM yes
	sshd_set UseDNS no
	[ "$NO_PWAUTH" = 1 ] && sshd_set PasswordAuthentication no
	[ -n "$usersSSH" ] && sshd_set AllowUsers "$usersSSH"
	chmod 600 /etc/ssh/sshd_config
	mkdir -p /run/sshd
	if sshd -t 2>>"$LOG"; then
		systemctl restart ssh
		echo "sshd_config validated and SSH restarted."
	else
		cp -a "$BACKUP/etc_ssh_sshd_config" /etc/ssh/sshd_config
		echo "WARNING: new sshd_config failed validation; the original was restored."
	fi
	ufw limit "$SSH_PORT/tcp" >/dev/null 2>&1
	echo "SSH port $SSH_PORT allowed (rate limited) on the firewall."
fi
echo "SSH is complete."

##### Telnet #####
section "Telnet"
if [ "$NEED_TELNET" = 0 ]; then
	fw_set deny 23/tcp 107/tcp 992/tcp
	apt_purge telnet telnetd inetutils-telnetd telnetd-ssl
	echo "Telnet ports have been denied and Telnet has been removed."
else
	fw_set allow 23/tcp
	echo "Telnet port has been allowed on the firewall."
fi
echo "Telnet is complete."

##### Mail #####
section "Mail"
if [ "$NEED_MAIL" = 0 ]; then
	fw_set deny 25/tcp 109/tcp 110/tcp 143/tcp 465/tcp 587/tcp 993/tcp 995/tcp
	systemctl disable --now exim4 postfix sendmail dovecot >/dev/null 2>&1
	apt_purge 'exim4*' postfix 'sendmail*' 'dovecot*'
	echo "Mail ports have been denied and mail servers (exim4, postfix, sendmail, dovecot) have been removed."
else
	fw_set allow 25/tcp 110/tcp 143/tcp 465/tcp 587/tcp 993/tcp 995/tcp
	echo "Mail ports have been allowed on the firewall."
fi
echo "Mail is complete."

##### Printing #####
section "Printing"
if [ "$NEED_PRINT" = 0 ]; then
	fw_set deny 631 515
	systemctl disable --now cups cups-browsed cups.socket cups.path >/dev/null 2>&1
	echo "Printing ports denied; CUPS services disabled."
else
	fw_set allow 631
	echo "IPP/CUPS port has been allowed on the firewall."
fi
echo "Printing is complete."

##### Database #####
section "MySQL/MariaDB/PostgreSQL"
if [ "$NEED_DB" = 0 ]; then
	fw_set deny 1433/tcp 1434/udp 3306/tcp 6446/tcp 5432/tcp
	systemctl disable --now mysql mariadb postgresql >/dev/null 2>&1
	apt_purge 'mysql*' 'mariadb*' 'postgresql*'
	echo "Database ports have been denied. MySQL, MariaDB and PostgreSQL have been removed."
else
	fw_set allow 3306/tcp
	if ! pkg_installed mariadb-server && ! pkg_installed mysql-server; then apt_install mariadb-server; fi
	if [ -d /etc/mysql ]; then
		bk /etc/mysql/my.cnf
		grep -rl 'bind-address' /etc/mysql 2>/dev/null | while read -r f; do
			cp -a "$f" "$BACKUP/$(echo "${f#/}" | tr '/' '_')"
			sed -i -E 's/^([[:space:]]*bind-address[[:space:]]*=).*/\1 127.0.0.1/' "$f"
		done
		systemctl restart mariadb mysql >/dev/null 2>&1
	fi
	echo "Database port allowed; bind-address set to 127.0.0.1 and service restarted."
fi
echo "Database is complete."

##### Web server #####
section "Web Server"
if [ "$NEED_HTTP" = 0 ]; then
	fw_set deny 80/tcp 443/tcp
	systemctl disable --now apache2 nginx lighttpd >/dev/null 2>&1
	apt_purge apache2 'apache2-*' 'libapache2-mod-*' nginx 'nginx-*' lighttpd
	echo "HTTP/HTTPS ports have been denied. Web servers have been removed."
	if [ -d /var/www ] && [ -n "$(ls -A /var/www 2>/dev/null)" ]; then
		loghead "Contents of /var/www"
		ls -laR /var/www >> "$LOG"
		if ask_yn "Delete everything in /var/www (it will be archived into backups first)?"; then
			tar -czf "$BACKUP/var-www.tar.gz" /var/www 2>/dev/null
			rm -rf /var/www/*
			echo "Web server files have been archived and removed."
		fi
	fi
else
	fw_set allow 80/tcp 443/tcp
	if ! pkg_installed apache2 && ! pkg_installed nginx; then apt_install apache2; fi
	if pkg_installed apache2; then
		bk /etc/apache2/apache2.conf /etc/apache2/conf-available/security.conf
		SEC=/etc/apache2/conf-available/security.conf
		conf_set "$SEC" ServerTokens Prod " "
		conf_set "$SEC" ServerSignature Off " "
		conf_set "$SEC" TraceEnable Off " "
		a2enconf security >/dev/null 2>&1
		a2dismod userdir autoindex >/dev/null 2>&1
		chown -R root:root /etc/apache2
		if apache2ctl configtest >/dev/null 2>&1; then
			systemctl reload apache2
		else
			echo "WARNING: apache2ctl configtest failed; check the Apache configuration."
		fi
		echo "Apache2 hardened: ServerTokens Prod, signature off, TRACE off, userdir/autoindex disabled."
	fi
	echo "HTTP/HTTPS ports have been allowed on the firewall."
fi
echo "Web Server is complete."

##### DNS #####
section "DNS"
if [ "$NEED_DNS" = 0 ]; then
	fw_set deny 53
	systemctl disable --now named bind9 >/dev/null 2>&1
	apt_purge bind9
	echo "DNS port has been denied. BIND has been removed."
else
	fw_set allow 53
	echo "DNS port has been allowed on the firewall."
fi
echo "DNS is complete."

##### Remote desktop #####
section "Remote desktop"
if [ "$NEED_RDP" = 0 ]; then
	fw_set deny 3389 512/tcp 513/tcp 514/tcp 5900:5909/tcp
	apt_purge 'rsh*' xrdp 'vnc*' 'tigervnc*' tightvncserver x11vnc vino krfb 'remmina*' 'freerdp*' rstatd
	echo "Remote desktop ports have been denied. Remote desktop applications have been removed."
else
	echo "Nothing here yet."
fi
echo "Remote desktop is complete."

####################################PROHIBITED FILE SEARCH####################################

section "PROHIBITED FILES"
if [ "$ALLOW_MEDIA" = 0 ]; then
	find_by_ext "Audio files" midi mid mod mp3 mp2 mpa m4a abs mpega au snd wav aiff aif sid flac ogg opus aac wma wax ra ram
	find_by_ext "Video files" mpeg mpg mpe dl movie movi mv iff anim5 anim3 anim7 avi vfw avx fli flc mov qt spl swf dcr dir dxr rm smi rv wmv asf asx wmx 3gp mp4 flv m4v mkv webm
	find_by_ext "Image files" tiff tif rs im1 gif jpeg jpg jpe png rgb xwd xpm ppm pbm pgm pcx ico svg svgz bmp img webp
fi
find_by_ext "Other files" txt exe msi bat sh
find_by_ext "PHP files" php

if [ -f /etc/rc.local ]; then
	bk /etc/rc.local
	printf '#!/bin/sh\nexit 0\n' > /etc/rc.local
	echo "Any startup scripts in rc.local have been removed."
fi

loghead "Shell scripts in /bin (/usr/bin) that are not part of a package (review; NOT deleted)"
find /usr/bin -name "*.sh" -type f -print 2>/dev/null | while read -r f; do dpkg -S "$f" >/dev/null 2>&1 || echo "$f"; done >> "$LOG"

loghead "World-writable files"
find_all -type f -perm -0002
loghead "World-writable directories without the sticky bit"
find_all -type d -perm -0002 ! -perm -1000
loghead "SUID/SGID files (compare with a known-good list)"
find_all -type f \( -perm -4000 -o -perm -2000 \)
loghead "Files with no owner or group"
find_all \( -nouser -o -nogroup \)
echo "World-writable, SUID/SGID and unowned files have been listed in Script.log."
echo "(Replaces the old 'everything between 700 and 777' listing, which matched nearly every executable.)"

####################################UNWANTED SOFTWARE/SERVICES REMOVAL####################################

section "UNWANTED SOFTWARE"
apt_purge netcat netcat-openbsd netcat-traditional ncat pnetcat socat sock socket sbd
rm -f /usr/bin/nc
echo "Netcat and related tools have been removed."
apt_purge john john-data hydra hydra-gtk aircrack-ng fcrackzip lcrack ophcrack ophcrack-cli pdfcrack pyrit rarcrack sipcrack irpas crack crack-common medusa hashcat ncrack dsniff
echo "Password crackers have been removed."
apt_purge logkeys
echo "LogKeys has been removed."
apt_purge zeitgeist-core zeitgeist-datahub python-zeitgeist rhythmbox-plugin-zeitgeist zeitgeist
echo "Zeitgeist has been removed."
apt_purge nfs-kernel-server nfs-common portmap rpcbind autofs
echo "NFS has been removed."
if [ "$NEED_HTTP" = 0 ]; then apt_purge nginx 'nginx-*'; fi
apt_purge inetd openbsd-inetd xinetd 'inetutils-*'
echo "Inetd (super-server) and inet utilities have been removed."
apt_purge vnc4server vncsnapshot vtgrab
echo "VNC has been removed."
apt_purge snmp snmpd
echo "SNMP has been removed."
apt_purge zenmap nmap 'wireshark*' nikto
echo "Network scanners have been removed."
apt_purge 'cyphesis*' minetest 'freeciv*' aisleriot 'wesnoth*' manaplus gameconqueror
echo "Games have been removed."
apt_purge talk talkd kdump-tools kexec-tools wordpress 'vpnc*' nis yp-tools tftpd atftpd tftpd-hpa 'ettercap*' yersinia 'deluge*' ircd-irc2 linuxdcpp rfdump
echo "Other unwanted services and tools have been removed."

loghead "Possible hacking tools still installed (ignore libcrack2, cracklib-runtime)"
dpkg -l | grep -Ei "crack|hack|sniff|spoof|keylog" >> "$LOG"
echo "Check Script.log for any hacking tools still installed (not counting libcrack2 or cracklib-runtime)."

####################################INSTALLATIONS####################################

section "INSTALLATIONS"
if pkg_available firefox-esr; then apt_install firefox-esr; else apt_install firefox; fi
apt_install hardinfo chkrootkit portsentry lynis gufw rkhunter debsums
apt_install apparmor apparmor-utils apparmor-profiles apparmor-profiles-extra
apt_install clamav clamav-freshclam
apt_install unattended-upgrades apt-listchanges
apt-get "${APT_OPTS[@]}" install --reinstall coreutils >>"$LOG" 2>&1
systemctl enable --now apparmor >/dev/null 2>&1
loghead "AppArmor status"
aa-status >> "$LOG" 2>&1
echo "Firefox, hardinfo, chkrootkit, portsentry, lynis, gufw, rkhunter, debsums, AppArmor, clamav and unattended-upgrades handled."
echo "Coreutils has been reinstalled."

####################################PASSWORD POLICY####################################

section "PASSWORD POLICY"
bk /etc/login.defs /etc/pam.d/common-auth /etc/pam.d/common-password /etc/pam.d/common-account /etc/security/pwquality.conf /etc/security/faillock.conf
conf_set /etc/login.defs PASS_MAX_DAYS 30 " "
conf_set /etc/login.defs PASS_MIN_DAYS 3 " "
conf_set /etc/login.defs PASS_WARN_AGE 7 " "
conf_set /etc/login.defs UMASK 027 " "
echo "Password aging set in /etc/login.defs (UMASK 027)."

# libpam-cracklib no longer exists on Debian 11+; libpam-pwquality replaces it.
apt_install libpam-pwquality
PWQ=/etc/security/pwquality.conf
conf_set "$PWQ" minlen 16 " = "
conf_set "$PWQ" dcredit -1 " = "
conf_set "$PWQ" ucredit -1 " = "
conf_set "$PWQ" lcredit -1 " = "
conf_set "$PWQ" ocredit -1 " = "
conf_set "$PWQ" maxrepeat 2 " = "
conf_set "$PWQ" difok 4 " = "
conf_set "$PWQ" usercheck 1 " = "
conf_set "$PWQ" gecoscheck 1 " = "
echo "Password complexity set in pwquality.conf (min 16, upper+lower+digit+symbol, max 2 repeats)."

# Account lockout. pam_tally2 was removed in Debian 11; pam_faillock replaces it and is
# wired in through pam-auth-update profiles so the common-* files stay package-managed.
case "$CODENAME" in
	stretch|buster)
		grep -q pam_tally2 /etc/pam.d/common-auth || \
			echo "auth required pam_tally2.so deny=5 unlock_time=1800 onerr=fail audit even_deny_root_account silent" >> /etc/pam.d/common-auth
		echo "Account lockout set with pam_tally2 (legacy release)."
		;;
	*)
		cat > /usr/share/pam-configs/faillock_notify <<'EOF'
Name: Notify on failed login attempts
Default: no
Priority: 1024
Auth-Type: Primary
Auth:
	required	pam_faillock.so preauth
EOF
		cat > /usr/share/pam-configs/faillock <<'EOF'
Name: Enforce failed login attempt counter
Default: no
Priority: 0
Auth-Type: Primary
Auth:
	[default=die]	pam_faillock.so authfail
	sufficient	pam_faillock.so authsucc
Account-Type: Primary
Account:
	required	pam_faillock.so
EOF
		FLC=/etc/security/faillock.conf
		conf_set "$FLC" deny 5 " = "
		conf_set "$FLC" unlock_time 1800 " = "
		conf_set "$FLC" fail_interval 900 " = "
		grep -q '^even_deny_root' "$FLC" || echo "even_deny_root" >> "$FLC"
		grep -q '^audit' "$FLC" || echo "audit" >> "$FLC"
		# --force regenerates the common-* files from the profiles, which also wipes any
		# tampering (extra pam_permit lines, backdoors) in /etc/pam.d/common-*.
		pam-auth-update --package --force --enable unix pwquality faillock faillock_notify >>"$LOG" 2>&1
		echo "Account lockout set with pam_faillock (5 failures, 30 minute lockout)."
		;;
esac
# remove nullok (blank passwords) and add password history
sed -i -E 's/[[:space:]]nullok(_secure)?//' /etc/pam.d/common-auth
if ! grep -Eq '^password.*pam_unix\.so.*remember=' /etc/pam.d/common-password; then
	sed -i -E '/^password.*pam_unix\.so/ s/$/ remember=5/' /etc/pam.d/common-password
fi
echo "Blank passwords disallowed; password history (remember=5) set."
loghead "PAM common-auth / common-password (verify they look sane)"
grep -v '^#' /etc/pam.d/common-auth /etc/pam.d/common-password >> "$LOG"

####################################CRONTAB####################################

section "CRONTAB"
crontab -l > "$BACKUP/crontab-root-old" 2>/dev/null
crontab -r 2>/dev/null
loghead "Per-user crontabs and /etc/cron.d (review)"
ls -la /var/spool/cron/crontabs /etc/cron.d >> "$LOG" 2>&1
echo "Root's crontab has been backed up and removed."
rm -f /etc/cron.deny /etc/at.deny
echo root > /etc/cron.allow
echo root > /etc/at.allow
chown root:crontab /etc/cron.allow 2>/dev/null || chown root:root /etc/cron.allow
chown root:daemon /etc/at.allow 2>/dev/null || chown root:root /etc/at.allow
chmod 640 /etc/cron.allow /etc/at.allow
echo "Only root allowed in cron and at (Debian ownership: crontab/daemon group, mode 640)."

####################################FIREFOX####################################

section "FIREFOX"
GIT_WAS_INSTALLED=0
pkg_installed git && GIT_WAS_INSTALLED=1
apt_install git make
FF_TMP=$(mktemp -d)
if git clone -q https://github.com/pyllyukko/user.js "$FF_TMP/user.js" 2>>"$LOG"; then
	( cd "$FF_TMP/user.js" && make systemwide_user.js >>"$LOG" 2>&1 )
	for d in /etc/firefox-esr /etc/firefox /usr/lib/firefox-esr/defaults/pref /usr/lib/firefox/defaults/pref; do
		[ -d "$d" ] && cp "$FF_TMP/user.js/systemwide_user.js" "$d/syspref.js" && echo "System-wide Firefox prefs written to $d/syspref.js"
	done
	for p in "$REAL_HOME"/.mozilla/firefox/*.default*; do
		[ -d "$p" ] || continue
		cp "$FF_TMP/user.js/user.js" "$p/user.js"
		chown "$REAL_USER:$REAL_GROUP" "$p/user.js"
		echo "user.js installed into profile $p"
	done
	echo "Firefox has been hardened. Open Firefox once so the profile exists, then re-run this section if no profile was found."
else
	echo "Could not clone user.js (no network?). Firefox was not hardened."
fi
rm -rf "$FF_TMP"
[ "$GIT_WAS_INSTALLED" = 0 ] && apt_purge git

####################################AUDIT POLICY####################################

section "AUDIT POLICY"
apt_install auditd audispd-plugins
mkdir -p /etc/audit/rules.d
cat > /etc/audit/rules.d/cyberpatriot.rules <<'EOF'
-a always,exit -F arch=b64 -F euid=0 -S execve -k rootcmd
-a always,exit -F arch=b32 -F euid=0 -S execve -k rootcmd
EOF
# auditd 3.x keeps plugins in /etc/audit/plugins.d; older releases use /etc/audisp/plugins.d
for f in /etc/audit/plugins.d/syslog.conf /etc/audisp/plugins.d/syslog.conf; do
	[ -f "$f" ] && sed -i 's/^active.*/active = yes/' "$f"
done
systemctl enable --now auditd >/dev/null 2>&1
augenrules --load >/dev/null 2>&1
auditctl -e 1 >/dev/null 2>&1
echo "Audit service has been installed and started."

####################################DISABLE AUTOMATIC MOUNTING####################################

section "AUTOMOUNT"
systemctl disable --now autofs >/dev/null 2>&1
echo "install usb-storage /bin/true" > /etc/modprobe.d/disable-usb-storage.conf
mkdir -p /etc/dconf/profile /etc/dconf/db/local.d
if [ ! -f /etc/dconf/profile/user ]; then
	printf 'user-db:user\nsystem-db:local\n' > /etc/dconf/profile/user
elif ! grep -q 'system-db:local' /etc/dconf/profile/user; then
	echo 'system-db:local' >> /etc/dconf/profile/user
fi
printf '[org/gnome/desktop/media-handling]\nautomount=false\nautomount-open=false\n' > /etc/dconf/db/local.d/00-media-automount
dconf update >/dev/null 2>&1
echo "Automatic mounting has been disabled (USB storage module blocked; GNOME automount off)."

####################################UPDATES####################################

section "UPDATES"
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Download-Upgradeable-Packages "1";
APT::Periodic::AutocleanInterval "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
echo "Daily update checks, downloads, autoclean and unattended upgrades enabled."

apt-get -qq update >>"$LOG" 2>&1
apt-get "${APT_OPTS[@]}" upgrade >>"$LOG" 2>&1
apt-get "${APT_OPTS[@]}" full-upgrade >>"$LOG" 2>&1
echo "Debian has checked for updates and has been upgraded."

case "$(dpkg --print-architecture)" in
	amd64) KERNEL_PKG=linux-image-amd64 ;;
	arm64) KERNEL_PKG=linux-image-arm64 ;;
	i386)  KERNEL_PKG=linux-image-686-pae ;;
	*)     KERNEL_PKG="" ;;
esac
[ -n "$KERNEL_PKG" ] && apt_install "$KERNEL_PKG"
echo "Kernel updates checked for and upgraded."

apt-get "${APT_OPTS[@]}" install --only-upgrade openssl >>"$LOG" 2>&1
apt-get "${APT_OPTS[@]}" autoremove --purge >>"$LOG" 2>&1
apt-get -y -qq autoclean >>"$LOG" 2>&1
apt-get -y -qq clean >>"$LOG" 2>&1
echo "All unused packages have been removed."

if env x='() { :;}; echo VULNERABLE' bash -c "echo Bash vulnerability test" 2>/dev/null | grep -q VULNERABLE; then
	echo "WARNING: this system is vulnerable to Shellshock."
else
	echo "Shellshock Bash vulnerability test passed."
fi
echo "Check that all update settings are correct (Settings / Software & Updates, or /etc/apt)."

####################################LOGS####################################

section "LOGS"
{
	echo "User Accounts:"
	awk -F: '$3>=1000 && $3<60000 {print $0}' /etc/passwd
	echo
	echo "System Accounts:"
	awk -F: '!($3>=1000 && $3<60000) {print $0}' /etc/passwd
} > "$LOGS/allusers.txt"
echo "All users have been logged."
cp /etc/services "$LOGS/allports.log"
dpkg -l > "$LOGS/packages.log"
apt-mark showmanual > "$LOGS/manuallyinstalled.log"
systemctl list-unit-files --type=service --state=enabled --no-pager > "$LOGS/enabledservices.txt" 2>&1
systemctl list-units --type=service --state=running --no-pager > "$LOGS/runningservices.txt" 2>&1
ps ax > "$LOGS/processes.log"
ss -l > "$LOGS/socketconnections.log"
ss -tulnp > "$LOGS/listeningports.log"
if [ -f /var/log/auth.log ]; then cp /var/log/auth.log "$LOGS/auth.log"; else journalctl -b --no-pager SYSLOG_FACILITY=4 SYSLOG_FACILITY=10 > "$LOGS/auth.log" 2>&1; fi
if [ -f /var/log/syslog ]; then cp /var/log/syslog "$LOGS/syslog.log"; else journalctl -b --no-pager > "$LOGS/syslog.log" 2>&1; fi
echo "Package, service, process, port, auth and system logs created in the logs folder."

####################################ANTIVIRUS/SYSTEM SCANS####################################

cat > "$DESKTOP/antivirus_commands.txt" <<'EOF'
USE SUDO

chkrootkit -q
----------
lynis audit system
----------
rkhunter --update
rkhunter --propupd
rkhunter -c --enable all --disable none
----------
systemctl stop clamav-freshclam
freshclam
systemctl start clamav-freshclam
clamscan -r --bell -i /
----------
debsums -c        (lists files that no longer match their package checksums)
EOF

chown -R "$REAL_USER:$REAL_GROUP" "$BACKUP" "$LOGS" "$LOG" "$DESKTOP/antivirus_commands.txt"
chmod -R go-rwx "$BACKUP" "$LOGS" "$LOG"

echo
echo "Script is complete. Run the antivirus/system scan commands using sudo from antivirus_commands.txt on the Desktop."
echo "(Wait for freshclam to finish updating before running clamscan.)"
echo "Check ~/Desktop/Script.log for other things to look at. Refer to the checklist for other things to do."
