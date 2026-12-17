#!/bin/bash
set -x

#Install utils
apt update && apt -y --no-install-recommends install ca-certificates curl jq unzip > /dev/null 2>&1

# fail fast should there be a problem installing curl / jq packages
type curl || exit 1
type jq || exit 1

#Check if Home data exists, if not create it.
if [ ! -d "$AKASH_HOME/data" ]
then
/bin/akash genesis init --chain-id "$AKASH_CHAIN_ID" "$AKASH_MONIKER"
cd "$AKASH_HOME/data" || exit
if [ "${LOCALNET_ENABLED:-false}" == true ]; then
# localnet (.Values.localnet): create a new single-validator chain instead of joining a network.
# Keys go to the node's test keyring so they can be exported later.
for account in $LOCALNET_ACCOUNTS; do
  /bin/akash keys add "${account%%=*}" || exit 1
  /bin/akash genesis add-account "${account%%=*}" "${account#*=}" || exit 1
done
/bin/akash genesis gentx validator "$LOCALNET_VALIDATOR_STAKE" --min-self-delegation 1 --chain-id "$AKASH_CHAIN_ID" || exit 1
/bin/akash genesis collect || exit 1
/bin/akash genesis validate || exit 1
sed -i "s/^timeout_commit = .*/timeout_commit = \"$LOCALNET_TIMEOUT_COMMIT\"/" "$AKASH_HOME/config/config.toml"
else
GENESIS_URL=$(curl -sSf "$AKASH_META_URL" | jq -r '.codebase.genesis.genesis_url')
curl -sSf "$GENESIS_URL" > "$AKASH_HOME/config/genesis.json"
if [ "$AKASH_STATESYNC_ENABLE" == true ]; then
  echo "state-sync is enabled, figure the right trust height & derive its hash"

  export SNAP_RPC1="{{ .Values.state_sync.rpc1 }}"
  export SNAP_RPC2="{{ .Values.state_sync.rpc2 }}"

  LATEST_HEIGHT=$(curl -Ls "$SNAP_RPC1/block" | jq -r .result.block.header.height)
  HEIGHT_OFFSET="{{ .Values.state_sync.height_offset }}"
  BLOCK_HEIGHT=$((LATEST_HEIGHT - HEIGHT_OFFSET))
  TRUST_HASH=$(curl -Ls "$SNAP_RPC1/block?height=$BLOCK_HEIGHT" | jq -r .result.block_id.hash)

  echo "TRUST HEIGHT: $BLOCK_HEIGHT"
  echo "TRUST HASH: $TRUST_HASH"

  export AKASH_STATESYNC_TRUST_HEIGHT=$BLOCK_HEIGHT
  export AKASH_STATESYNC_TRUST_HASH=$TRUST_HASH

  # Make sure we state-sync the node first if it has never been synced before
  export AKASH_HALT_HEIGHT=$LATEST_HEIGHT
  /bin/akash start

else
  if [ "$AKASH_CHAIN_ID" == "akashnet-2" ]; then
    apt -y --no-install-recommends install aria2 lz4 liblz4-tool wget > /dev/null 2>&1
    case "$SNAPSHOT_PROVIDER" in

      "akash")
        SNAPSHOT_URL="https://snapshots.akash.network/akashnet-2/latest"
        echo "Using default akash blockchain snapshot, $SNAPSHOT_URL"
        aria2c --out=snapshot.tar.lz4 --summary-interval 15 --check-certificate=false --max-tries=99 --retry-wait=5 --always-resume=true --max-file-not-found=99 --conditional-get=true -s 8 -x 8 -k 1M -j 1 "$SNAPSHOT_URL"
        lz4 -c -d snapshot.tar.lz4 | tar -x -C "$AKASH_HOME"
        rm -rf snapshot.tar.lz4
        ;;

      "polkachu")
        SNAPSHOTS_DIR_URL="https://snapshots.polkachu.com/snapshots/"
        USER_AGENT="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.124 Safari/537.36"
        LATEST=$(curl -s -A "$USER_AGENT" "$SNAPSHOTS_DIR_URL" | grep -oP 'akash/[^<]+\.tar\.lz4' | tail -n1)
        SNAPSHOT_URL="https://snapshots.polkachu.com/snapshots/"
        aria2c --out=snapshot.tar.lz4 --check-certificate=false --max-tries=99 --retry-wait=5 --always-resume=true --max-file-not-found=99 --conditional-get=true -s 8 -x 8 -k 1M -j 1 "${SNAPSHOT_URL}${LATEST}"
        lz4 -c -d snapshot.tar.lz4 | tar -x -C "$AKASH_HOME"
        rm -rf snapshot.tar.lz4
        ;;

      "autostake")
        SNAPSHOTS_DIR_URL="https://autostake.com/networks/akash/"
        USER_AGENT="Mozilla/5.0 (X11; Ubuntu; Linux x86_64; rv:91.0) Gecko/20100101 Firefox/91.0"
        SNAPSHOT_URL=$(curl -H "$USER_AGENT" -s "$SNAPSHOTS_DIR_URL" | grep -oP 'SNAP_URL="\K[^"]+')
        aria2c --out=snapshot.tar.lz4 --check-certificate=false --max-tries=99 --retry-wait=5 --always-resume=true --max-file-not-found=99 --conditional-get=true -s 8 -x 8 -k 1M -j 1 "${SNAPSHOT_URL}"
        lz4 -c -d snapshot.tar.lz4 | tar -x -C "$AKASH_HOME"
        rm -rf snapshot.tar.lz4
        ;;

      "c29r3")
        SNAP_NAME=$(curl -s https://snapshots.c29r3.xyz/akash/ | egrep -o ">$AKASH_CHAIN_ID.*tar" | tr -d ">")
        echo "Using c29r3.xyz blockchain snapshot, https://snapshots.c29r3.xyz/akash/${SNAP_NAME}"
        aria2c --out=snapshot.tar --summary-interval 15 --check-certificate=false --max-tries=99 --retry-wait=5 --always-resume=true --max-file-not-found=99 --conditional-get=true -s 8 -x 8 -k 1M -j 1 "https://snapshots.c29r3.xyz/akash/${SNAP_NAME}"
        tar -xf snapshot.tar -C "$AKASH_HOME/data"
        rm -rf snapshot.tar
        ;;

      *)
        SNAPSHOTS_DIR_URL="https://snapshots.polkachu.com/snapshots/"
        USER_AGENT="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.124 Safari/537.36"
        LATEST=$(curl -s -A "$USER_AGENT" "$SNAPSHOTS_DIR_URL" | grep -oP 'akash/[^<]+\.tar\.lz4' | tail -n1)
        SNAPSHOT_URL="https://snapshots.polkachu.com/snapshots/"
        aria2c --out=snapshot.tar.lz4 --check-certificate=false --max-tries=99 --retry-wait=5 --always-resume=true --max-file-not-found=99 --conditional-get=true -s 8 -x 8 -k 1M -j 1 "${SNAPSHOT_URL}${LATEST}"
        lz4 -c -d snapshot.tar.lz4 | tar -x -C "$AKASH_HOME"
        rm -rf snapshot.tar.lz4
        ;;

    esac

  fi
fi
fi
else
  echo "Found Akash data folder!"
  cd "$AKASH_HOME/data" || exit
fi

# Persistent peers and seeds for the main container (start.sh reads these files).
# Static peers (akash_node.peers) win; when they are empty and NODE_PEERS_FROM_META is true,
# use the peers and seeds published in the network's meta.json. extra_peers are always added.
PEERS="$NODE_PEERS"
SEEDS=""
if [ "${LOCALNET_ENABLED:-false}" != true ] && [ -z "$PEERS" ] && [ "$NODE_PEERS_FROM_META" == true ]; then
  META=$(curl -sSf --retry 5 --retry-delay 3 "$AKASH_META_URL")
  PEERS=$(jq -r '[.peers.persistent_peers[]? | .id + "@" + .address] | join(",")' <<<"$META")
  SEEDS=$(jq -r '[.peers.seeds[]? | .id + "@" + .address] | join(",")' <<<"$META")
  echo "peers from $AKASH_META_URL: $(tr ',' '\n' <<<"$PEERS" | grep -c @) persistent, $(tr ',' '\n' <<<"$SEEDS" | grep -c @) seeds"
fi
if [ -n "$NODE_EXTRA_PEERS" ]; then
  PEERS="${NODE_EXTRA_PEERS}${PEERS:+,$PEERS}"
fi
printf '%s' "$PEERS" > "$AKASH_HOME/.persistent_peers"
printf '%s' "$SEEDS" > "$AKASH_HOME/.seeds"

# Cosmovisor: $AKASH_HOME/cosmovisor/{genesis,upgrades/<name>}/bin/akash, binary in $AKASH_HOME/.bin.
if [ "$COSMOVISOR_ENABLED" == true ]; then
  case "$(uname -m)" in
    x86_64) ARCH=amd64 ;;
    aarch64 | arm64) ARCH=arm64 ;;
    *) echo "unsupported arch $(uname -m)"; exit 1 ;;
  esac
  CV_BIN="$AKASH_HOME/.bin/cosmovisor"
  CV_HOME="$AKASH_HOME/cosmovisor"
  mkdir -p "$AKASH_HOME/.bin" "$CV_HOME/genesis/bin" "$CV_HOME/upgrades"

  if [ ! -x "$CV_BIN" ] || [ "$(cat "$AKASH_HOME/.bin/cosmovisor.version" 2>/dev/null)" != "$COSMOVISOR_VERSION" ]; then
    CV_URL="${COSMOVISOR_URL:-https://github.com/cosmos/cosmos-sdk/releases/download/cosmovisor%2F${COSMOVISOR_VERSION}/cosmovisor-${COSMOVISOR_VERSION}-linux-${ARCH}.tar.gz}"
    echo "installing cosmovisor $COSMOVISOR_VERSION from $CV_URL"
    TMP=$(mktemp -d)
    curl -sSfL --retry 5 --retry-delay 3 -o "$TMP/cv.tar.gz" "$CV_URL" || exit 1
    tar -xzf "$TMP/cv.tar.gz" -C "$TMP" || exit 1
    install -m 0755 "$(find "$TMP" -type f -name cosmovisor | head -1)" "$CV_BIN" || exit 1
    echo "$COSMOVISOR_VERSION" > "$AKASH_HOME/.bin/cosmovisor.version"
    rm -rf "$TMP"
  fi

  # The image's binary is the genesis binary.
  install -m 0755 /bin/akash "$CV_HOME/genesis/bin/akash"
  IMAGE_VERSION="v$(/bin/akash version 2>/dev/null | tail -1 | sed 's/^v//')"

  # A restored snapshot carries data/upgrade-info.json for the last upgrade. Cosmovisor must start
  # from upgrades/<name> with a copy of that file, or it treats the applied upgrade as a new one.
  if [ -f "$AKASH_HOME/data/upgrade-info.json" ]; then
    UPGRADE_NAME=$(jq -r '.name' "$AKASH_HOME/data/upgrade-info.json")
    UPGRADE_DIR="$CV_HOME/upgrades/$UPGRADE_NAME"
    mkdir -p "$UPGRADE_DIR/bin"
    if [ ! -x "$UPGRADE_DIR/bin/akash" ]; then
      if [ "$UPGRADE_NAME" == "$IMAGE_VERSION" ]; then
        install -m 0755 /bin/akash "$UPGRADE_DIR/bin/akash"
      else
        # The image is older or newer than the chain: fetch the upgrade's binary from its info.json.
        INFO=$(jq -r '.info' "$AKASH_HOME/data/upgrade-info.json")
        if [[ $INFO == http* ]]; then INFO=$(curl -sSfL --retry 5 --retry-delay 3 "$INFO"); fi
        BIN_URL=$(jq -r --arg p "linux/$ARCH" '.binaries[$p] // empty' <<<"$INFO" 2>/dev/null)
        if [ -z "$BIN_URL" ]; then
          echo "no linux/$ARCH binary for $UPGRADE_NAME in its info; cosmovisor will try at start"
        else
          SUM=$(sed -n 's/.*[?&]checksum=sha256:\([0-9a-f]*\).*/\1/p' <<<"$BIN_URL")
          TMP=$(mktemp -d)
          echo "fetching $UPGRADE_NAME binary from ${BIN_URL%%\?*}"
          curl -sSfL --retry 5 --retry-delay 3 -o "$TMP/pkg" "${BIN_URL%%\?*}" || exit 1
          if [ -n "$SUM" ] && ! echo "$SUM  $TMP/pkg" | sha256sum -c - > /dev/null; then
            echo "checksum mismatch for $UPGRADE_NAME"; exit 1
          fi
          case "$BIN_URL" in
            *.zip*) unzip -q -o "$TMP/pkg" -d "$TMP/x" || exit 1 ;;
            *.tar.gz* | *.tgz*) mkdir -p "$TMP/x" && tar -xzf "$TMP/pkg" -C "$TMP/x" || exit 1 ;;
            *) mkdir -p "$TMP/x" && cp "$TMP/pkg" "$TMP/x/akash" ;;
          esac
          install -m 0755 "$(find "$TMP/x" -type f -name akash | head -1)" "$UPGRADE_DIR/bin/akash" || exit 1
          rm -rf "$TMP"
        fi
      fi
    fi
    cp "$AKASH_HOME/data/upgrade-info.json" "$UPGRADE_DIR/upgrade-info.json"
    ln -sfn "upgrades/$UPGRADE_NAME" "$CV_HOME/current"
  elif [ ! -e "$CV_HOME/current" ]; then
    ln -sfn genesis "$CV_HOME/current"
  fi
  echo "cosmovisor current -> $(readlink "$CV_HOME/current") ($("$CV_HOME/current/bin/akash" version 2>/dev/null | tail -1))"
fi

if [[ $AKASH_DEBUG == "true" ]]; then sleep 5000; fi