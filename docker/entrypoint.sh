#!/bin/bash
# urfd-reflector entrypoint: writes urfd.ini and tcd.ini from environment variables, then runs urfd,
# the transcoder (tcd) and the dashboard. If urfd or the dashboard stops, the container stops and
# Docker's restart policy starts it again; tcd is restarted inside the container.
set -euo pipefail

CFG=/app/config
DATA=/app/data
mkdir -p "$CFG" "$DATA"

up() { echo "$1" | tr '[:lower:]' '[:upper:]'; }
true_() { case "$(up "${1:-}")" in TRUE|YES|1|ON) return 0 ;; *) return 1 ;; esac; }
tf() { if true_ "${1:-}"; then echo true; else echo false; fi; }
die() { echo "ERROR: $*" >&2; exit 1; }
clean() { local v=${1//=/-}; echo "${v//#/}"; }   # urfd's ini reader stops at '=' and '#'
in_modules() { [ -n "$1" ] && [[ "$MODULES" == *"$1"* ]]; }

# ------------------------------------------------------------------ general
CALLSIGN=$(up "${CALLSIGN:-URF???}")
MODULES=$(up "${MODULES:-ABC}")
[[ "$CALLSIGN" =~ ^URF[A-Z0-9]{3}$ ]] || die "CALLSIGN must look like URFXXX (got '$CALLSIGN')"
[[ "$MODULES" =~ ^[A-Z]{1,26}$ ]] || die "MODULES must be letters A-Z (got '$MODULES')"

if [ -n "${TZ:-}" ] && [ -e "/usr/share/zoneinfo/$TZ" ]; then
    ln -sf "/usr/share/zoneinfo/$TZ" /etc/localtime
    echo "$TZ" > /etc/timezone
else
    echo "UTC" > /etc/timezone
fi

# Modes. D-Star switches DCS, DExtra and DPlus together, unless one of them is set on its own.
DSTAR=$(tf "${DSTAR:-true}")
DCS=$(tf "${DCS:-$DSTAR}");  DEXTRA=$(tf "${DEXTRA:-$DSTAR}");  DPLUS=$(tf "${DPLUS:-$DSTAR}")
DMR=$(tf "${DMR:-true}");    DMRPLUS=$(tf "${DMRPLUS:-$DMR}")
YSF=$(tf "${YSF:-true}");    M17=$(tf "${M17:-true}")
P25=$(tf "${P25:-true}");    NXDN=$(tf "${NXDN:-true}")
URF=$(tf "${URF:-true}");    BM=$(tf "${BM:-false}")
G3=$(tf "${G3:-false}");     USRP=$(tf "${USRP:-false}")
TRANSCODER=$(tf "${TRANSCODER:-true}")

FIRST=${MODULES:0:1}
TC_MODULES=$(up "${TRANSCODED_MODULES:-$FIRST}")
YSF_MODULE=$(up "${YSF_MODULE-$FIRST}")
P25_MODULE=$(up "${P25_MODULE-$FIRST}")
NXDN_MODULE=$(up "${NXDN_MODULE-$FIRST}")
USRP_MODULE=$(up "${USRP_MODULE:-$FIRST}")

if [ "$TRANSCODER" = true ]; then
    [[ "$TC_MODULES" =~ ^[A-Z]+$ ]] || die "TRANSCODED_MODULES must be letters A-Z (got '$TC_MODULES')"
    for (( i = 0; i < ${#TC_MODULES}; i++ )); do
        in_modules "${TC_MODULES:$i:1}" || die "transcoded module ${TC_MODULES:$i:1} is not in MODULES=$MODULES"
    done
fi
for v in YSF P25 NXDN; do
    on=${!v}; m_var="${v}_MODULE"; m=${!m_var}
    if [ "$on" = true ] && [ -n "$m" ]; then
        in_modules "$m" || die "${v}_MODULE=$m is not in MODULES=$MODULES"
    fi
done
if [ "$USRP" = true ]; then
    [ "$TRANSCODER" = true ] && [[ "$TC_MODULES" == *"$USRP_MODULE"* ]] \
        || die "USRP needs a transcoded module: put USRP_MODULE=$USRP_MODULE in TRANSCODED_MODULES"
    [ -n "${USRP_IP:-}" ] || die "set USRP_IP (the AllStar node's address), or USRP=false"
fi

# ------------------------------------------------------------------ urfd.ini
if true_ "${KEEP_CONFIG:-false}" && [ -f "$CFG/urfd.ini" ]; then
    echo "Using the existing $CFG/urfd.ini (KEEP_CONFIG=true)"
else
    {
        echo "# Written by the container from its environment; set KEEP_CONFIG=true to keep your own."
        echo "[Names]"
        echo "Callsign = $CALLSIGN"
        echo "SysopEmail = $(clean "${EMAIL:-me@example.com}")"
        echo "Country = $(up "${COUNTRY:-US}")"
        echo "Sponsor = $(clean "${SPONSOR:-$CALLSIGN}")"
        echo "DashboardUrl = $(clean "${URL:-http://localhost}")"
        echo "Bootstrap = ${BOOTSTRAP:-xrf757.openquad.net}"
        echo
        echo "[IP Addresses]"
        echo "IPv4Binding = 0.0.0.0"
        true_ "${IPV6:-false}" && echo "IPv6Binding = ::"
        [ -n "${IPV4_EXT:-}" ] && echo "IPv4External = $IPV4_EXT"
        [ -n "${IPV6_EXT:-}" ] && echo "IPv6External = $IPV6_EXT"
        echo
        echo "[Modules]"
        echo "Modules = $MODULES"
        for (( i = 0; i < ${#MODULES}; i++ )); do
            m=${MODULES:$i:1}; var="MODULE$m"
            [ -n "${!var:-}" ] && echo "Description$m = $(clean "${!var}")"
        done
        echo
        echo "[Transcoder]"
        if [ "$TRANSCODER" = true ]; then
            echo "Port = 10100"
            echo "BindingAddress = 127.0.0.1"
            echo "Modules = $TC_MODULES"
        else
            echo "Port = 0"
        fi
        echo
        echo "[Brandmeister]";  echo "Enable = $BM";  echo "Port = 10002"; echo
        echo "[DCS]";           echo "Enable = $DCS";  echo "Port = 30051"; echo
        echo "[DExtra]";        echo "Enable = $DEXTRA"; echo "Port = 30001"; echo
        echo "[DPlus]";         echo "Enable = $DPLUS"; echo "Port = 20001"; echo
        echo "[G3]";            echo "Enable = $G3"; echo
        echo "[DMRPlus]";       echo "Enable = $DMRPLUS"; echo "Port = 8880"; echo
        echo "[M17]";           echo "Enable = $M17"; echo "Port = 17000"; echo
        echo "[MMDVM]";         echo "Enable = $DMR"; echo "Port = 62030"
        echo "DefaultId = ${DMR_DEFAULT_ID:-0}"; echo
        echo "[NXDN]";          echo "Enable = $NXDN"; echo "Port = 41400"
        [ -n "$NXDN_MODULE" ] && echo "AutoLinkModule = $NXDN_MODULE"
        echo "ReflectorID = ${NXDN_ID:-0}"; echo
        echo "[P25]";           echo "Enable = $P25"; echo "Port = 41000"
        [ -n "$P25_MODULE" ] && echo "AutoLinkModule = $P25_MODULE"
        echo "ReflectorID = ${P25_ID:-0}"; echo
        echo "[URF]";           echo "Enable = $URF"; echo "Port = 10017"; echo
        echo "[USRP]";          echo "Enable = $USRP"
        echo "Callsign = $(up "${USRP_CALLSIGN:-ALLSTAR}")"
        echo "IPAddress = ${USRP_IP:-127.0.0.1}"
        echo "RxPort = 34000"
        echo "TxPort = ${USRP_TXPORT:-32000}"
        echo "Module = $USRP_MODULE"
        [ -f "$CFG/usrp.clients" ] && echo "FilePath = $CFG/usrp.clients"
        echo
        echo "[YSF]";           echo "Enable = $YSF"; echo "Port = 42000"
        [ -n "$YSF_MODULE" ] && echo "AutoLinkModule = $YSF_MODULE"
        echo "EnableDGID = $(tf "${YSF_DGID:-true}")"
        echo "DefaultTxFreq = ${YSF_TX_FREQ:-446500000}"
        echo "DefaultRxFreq = ${YSF_RX_FREQ:-446500000}"
        echo "RegistrationID = ${YSF_ID:-0}"
        echo "RegistrationName = $(clean "${YSF_NAME:-$CALLSIGN}")"
        echo "RegistrationDescription = $(clean "${YSF_DESCRIPTION:-URF Reflector}")"
        echo
        # ID databases: "http" (default), "file" (only the file in /app/config) or "both"
        echo "[DMR ID DB]"
        echo "Mode = ${DMRID_MODE:-http}"
        echo "FilePath = $CFG/dmrid.dat"
        echo "URL = ${DMRID_URL:-http://xlxapi.rlx.lu/api/exportdmr.php}"
        echo "RefreshMin = 179"; echo
        echo "[NXDN ID DB]"
        echo "Mode = ${NXDNID_MODE:-http}"
        echo "FilePath = $CFG/nxdn.dat"
        echo "URL = ${NXDNID_URL:-https://radioid.net/static/nxdn.csv}"
        echo "RefreshMin = 1440"; echo
        echo "[YSF TX/RX DB]"
        echo "Mode = ${YSFDB_MODE:-http}"
        echo "FilePath = $CFG/ysfnode.dat"
        echo "URL = ${YSFDB_URL:-http://xlxapi.rlx.lu/api/exportysfrepeaters.php}"
        echo "RefreshMin = 191"; echo
        echo "[Files]"
        echo "PidPath = $DATA/urfd.pid"
        echo "XmlPath = $DATA/urfd.xml"
        echo "WhitelistPath = $CFG/urfd.whitelist"
        echo "BlacklistPath = $CFG/urfd.blacklist"
        echo "InterlinkPath = $CFG/urfd.interlink"
        echo "G3TerminalPath = $CFG/urfd.terminal"
    } > "$CFG/urfd.ini"
fi

for f in whitelist blacklist interlink terminal; do
    [ -f "$CFG/urfd.$f" ] || cp "/opt/urfd/defaults/urfd.$f" "$CFG/urfd.$f"
done
for f in dmrid.dat nxdn.dat ysfnode.dat; do touch "$CFG/$f"; done

# INTERLINK1, INTERLINK2, ... add lines to urfd.interlink, e.g. INTERLINK1=URF123 ABC
# (BLACKLISTn and WHITELISTn do the same for their files; the block between the markers is
# rewritten on every start, the rest of the file is yours)
envblock() {   # envblock VARPREFIX file
    local begin="# ---- $1n from the environment" end="# ---- end of $1n"
    sed "/^$begin/,/^$end/d" "$2" > "$2.tmp"
    if env | grep -q "^$1[0-9]*="; then
        { echo "$begin"; env | grep "^$1[0-9]*=" | sort -V | cut -d= -f2-; echo "$end"; } >> "$2.tmp"
    fi
    cat "$2.tmp" > "$2" && rm -f "$2.tmp"
}
envblock INTERLINK "$CFG/urfd.interlink"
envblock BLACKLIST "$CFG/urfd.blacklist"
envblock WHITELIST "$CFG/urfd.whitelist"

# ------------------------------------------------------------------ tcd.ini
if [ "$TRANSCODER" = true ]; then
    if true_ "${KEEP_CONFIG:-false}" && [ -f "$CFG/tcd.ini" ]; then
        echo "Using the existing $CFG/tcd.ini (KEEP_CONFIG=true)"
    else
        # With the mbelib-neo vocoders D-Star needs no gain (the +-16 dB of the example are for DVSI chips)
        cat > "$CFG/tcd.ini" <<EOF
# Written by the container from its environment; set KEEP_CONFIG=true to keep your own.
Port = 10100
ServerAddress = 127.0.0.1
Modules = $TC_MODULES
DStarGainIn   = ${DSTAR_GAIN_IN:-0}
DStarGainOut  = ${DSTAR_GAIN_OUT:-0}
DmrYsfGainIn  = ${DMR_GAIN_IN:--3}
DmrYsfGainOut = ${DMR_GAIN_OUT:-0}
UsrpTxGain    = ${USRP_TX_GAIN:-12}
UsrpRxGain    = ${USRP_RX_GAIN:--6}
EOF
    fi
fi

/usr/local/bin/inicheck -q "$CFG/urfd.ini" || die "$CFG/urfd.ini has errors (see above)"

# ------------------------------------------------------------------ dashboard (urfd's)
DASHBOARD=$(tf "${DASHBOARD:-true}")
if [ "$DASHBOARD" = true ]; then
    mkdir -p "$CFG/callhome"
    {
        echo "<?php"
        echo "date_default_timezone_set(trim(file_get_contents('/etc/timezone')));"
        echo "\$PageOptions['ContactEmail'] = '$(clean "${EMAIL:-}")';"
        echo "\$PageOptions['ModuleNames'] = array();"
        for (( i = 0; i < ${#MODULES}; i++ )); do
            m=${MODULES:$i:1}; var="MODULE$m"; name=${!var:-}
            echo "\$PageOptions['ModuleNames']['$m'] = '${name//\'/}';"
        done
        echo "\$Service['PIDFile'] = '$DATA/urfd.pid';"
        echo "\$Service['XMLFile'] = '$DATA/urfd.xml';"
        # Calling home lists the reflector at xlxapi.rlx.lu; its hash is kept in the config volume.
        echo "\$CallingHome['Active'] = $(tf "${CALLHOME:-false}");"
        echo "\$CallingHome['MyDashBoardURL'] = '$(clean "${URL:-http://localhost}")';"
        echo "\$CallingHome['Country'] = '${COUNTRY_NAME:-${COUNTRY:-}}';"
        echo "\$CallingHome['Comment'] = '$(clean "${DESCRIPTION:-}")';"
        echo "\$CallingHome['HashFile'] = '$CFG/callhome/callinghome.php';"
        echo "\$CallingHome['LastCallHomefile'] = '$CFG/callhome/lastcallhome.php';"
        echo "\$CallingHome['OverrideIPAddress'] = '${IPV4_EXT:-}';"
        echo "\$CallingHome['InterlinkFile'] = '$CFG/urfd.interlink';"
        echo "?>"
    } > /var/www/config.inc.php
fi

# ------------------------------------------------------------------ run
pids=()
stop() { kill -TERM "${pids[@]}" 2>/dev/null || true; wait || true; exit 0; }
trap stop TERM INT

echo "Starting urfd $CALLSIGN, modules $MODULES"
echo "  modes: DCS=$DCS DExtra=$DEXTRA DPlus=$DPLUS DMR=$DMR DMRPlus=$DMRPLUS YSF=$YSF M17=$M17" \
     "P25=$P25 NXDN=$NXDN URF=$URF BM=$BM G3=$G3 USRP=$USRP"
[ "$TRANSCODER" = true ] && echo "  transcoder (software, mbelib-neo) on modules $TC_MODULES"
/usr/local/bin/urfd "$CFG/urfd.ini" &
pids+=($!)

if [ "$TRANSCODER" = true ]; then
    # urfd waits for tcd; tcd exits if urfd isn't listening yet, so keep restarting it
    ( sleep 3; while true; do /usr/local/bin/tcd "$CFG/tcd.ini"; echo "tcd ended (exit $?); restarting in 5 s"; sleep 5; done ) &
    pids+=($!)
fi

if [ "$DASHBOARD" = true ]; then
    php -S "0.0.0.0:80" -t /var/www/html >/dev/null 2>&1 &
    pids+=($!)
fi

# Stop everything when one process ends
set +e
wait -n "${pids[@]}"
rc=$?
echo "A process ended (exit $rc); stopping the container"
kill -TERM "${pids[@]}" 2>/dev/null
pkill -TERM tcd 2>/dev/null
wait
exit "$rc"
