#!/bin/zsh
# One-time: creates a self-signed "Jitouch Local Signing" code-signing identity in a keychain of its own,
# ~/Library/Keychains/magic-flow-signing.keychain-db, unlocked by a random password in ~/.config/magic-flow/keychain-pass.
# build.sh uses it automatically, so the Accessibility permission survives rebuilds (re-grant once after the first build
# with it), and it signs from SSH and background shells too, which can't use the login keychain's keys.
# Undo: delete those two files.
set -euo pipefail
T=$(mktemp -d)
cat > $T/cs.cnf <<'EOF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Jitouch Local Signing
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config $T/cs.cnf -keyout $T/key.pem -out $T/cert.pem 2>/dev/null
KC=~/Library/Keychains/magic-flow-signing.keychain-db PWF=~/.config/magic-flow/keychain-pass
mkdir -p ~/.config/magic-flow && chmod 700 ~/.config/magic-flow
[[ -f $PWF ]] || { /usr/bin/openssl rand -hex 16 > $PWF; chmod 600 $PWF; }
[[ -f $KC ]] || security create-keychain -p "$(cat $PWF)" $KC
security unlock-keychain -p "$(cat $PWF)" $KC
security set-keychain-settings $KC # never locks itself
PW=$(/usr/bin/openssl rand -hex 12)
/usr/bin/openssl pkcs12 -export -inkey $T/key.pem -in $T/cert.pem -name "Jitouch Local Signing" -out $T/id.p12 -passout pass:$PW
security import $T/id.p12 -k $KC -P $PW -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$(cat $PWF)" $KC >/dev/null
rm -rf $T
security find-identity -p codesigning $KC | grep "Jitouch Local Signing"
