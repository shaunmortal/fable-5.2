#!/bin/zsh
# Run once. Makes a code-signing certificate that only this Mac knows, so that macOS keeps Jarvis's permissions across rebuilds
# (an ad-hoc signature changes with every build, and macOS then asks again). The certificate lives in its own keychain file
# in ~/.config/jarvis; the login keychain is not touched and nothing is trusted system-wide.
# To undo: security delete-keychain ~/.config/jarvis/signing.keychain-db; rm ~/.config/jarvis/signing.pass
set -e
dir=$HOME/.config/jarvis; keychain=$dir/signing.keychain-db; name="Jarvis Local"
if [ -f $keychain ]; then
  security find-certificate -c $name $keychain >/dev/null 2>&1 && { echo "Already set up: $keychain"; exit 0; }
  security delete-keychain $keychain  # left half made by an earlier run
fi
mkdir -p -m 700 $dir
# The keychain's own password: random, kept readable only by this user, and useful for nothing but this keychain.
pass=$(openssl rand -hex 24)
(umask 077; print -r -- $pass > $dir/signing.pass)
tmp=$(mktemp -d); trap 'rm -rf $tmp' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$name" -keyout $tmp/key.pem -out $tmp/cert.pem \
  -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
  -addext "basicConstraints=critical,CA:false" 2>/dev/null
searched=("${(@f)$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')}")
security create-keychain -p $pass $keychain
security list-keychains -d user -s $searched  # creating it added it to the list every app searches; this keeps it out
security set-keychain-settings $keychain
security unlock-keychain -p $pass $keychain
# 3DES and SHA-1 inside the bundle, because that is what `security import` reads; it only carries the key here.
openssl pkcs12 -export -inkey $tmp/key.pem -in $tmp/cert.pem -name $name -out $tmp/id.p12 -passout pass:$pass \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
security import $tmp/id.p12 -k $keychain -f pkcs12 -P $pass -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k $pass $keychain >/dev/null
echo "Made \"$name\" in $keychain"
