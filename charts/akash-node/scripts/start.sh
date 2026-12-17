#!/bin/bash
# Main container entrypoint. init.sh writes the peer lists and the Cosmovisor layout.
if [ -f "$AKASH_HOME/.persistent_peers" ]; then
  AKASH_P2P_PERSISTENT_PEERS="$(cat "$AKASH_HOME/.persistent_peers")"
  export AKASH_P2P_PERSISTENT_PEERS
fi
if [ -s "$AKASH_HOME/.seeds" ]; then
  AKASH_P2P_SEEDS="$(cat "$AKASH_HOME/.seeds")"
  export AKASH_P2P_SEEDS
fi

if [ "$COSMOVISOR_ENABLED" == true ]; then
  exec "$AKASH_HOME/.bin/cosmovisor" run start
fi
exec /bin/akash start
