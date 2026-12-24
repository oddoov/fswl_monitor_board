#!/bin/bash
# Linux utility stand-ins only touch this temporary tree.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
sandbox=$(mktemp -d /private/tmp/futsu-test.XXXXXXXX)
trap 'rm -rf -- "$sandbox"' EXIT
cd "$sandbox"
mkdir -p home bin public/assets dist/assets out
export HOME="$sandbox/home" PATH="$sandbox/bin:$PATH" LIVE="$sandbox/public" JAR="$sandbox/test.jar"
printf 'old jar' > test.jar
printf 'old index' > public/index.html
printf 'old js' > public/assets/app.js
printf 'protected' > public/.env
printf 'new index' > dist/index.html
printf 'new js' > dist/assets/app.js
printf 'more' > dist/assets/more.js
cat > bin/systemctl <<'MOCK'
#!/bin/bash
case "$1" in
    show) echo "ExecStart=/bin/java -jar $JAR";;
    restart) echo "$2" >> "$HOME/restarts"; if [[ -f "$HOME/fail" ]]; then rm "$HOME/fail"; exit 1; fi;;
    is-active) exit 0;;
    *) exit 2;;
esac
MOCK
cat > bin/curl <<'MOCK'
#!/bin/bash
if [[ "$*" == *'served.html'* ]]; then cp "$LIVE/index.html" served.html; fi
MOCK
cat > bin/sha256sum <<'MOCK'
#!/bin/bash
exec shasum -a 256 "$@"
MOCK
if [[ $(uname) = Darwin ]]; then
    cat > bin/chmod <<'MOCK'
#!/bin/bash
if [[ "$1" == --reference=* ]]; then exec /bin/chmod "$(stat -f %Lp "${1#*=}")" "$2"; fi
exec /bin/chmod "$@"
MOCK
    echo -e '#!/bin/bash\nexit 0' > bin/chown
fi
/bin/chmod +x bin/*
archive() {
    tar -czf out/bundle.tgz -C out/stage .
    digest=$(shasum -a 256 out/bundle.tgz | cut -d ' ' -f1)
}
install_build() {
    bash "$root/Resources/remote.sh" "$@" < out/bundle.tgz
}
if bash "$root/Resources/package.sh" web "$sandbox/out" 'exit 7' dist ''; then exit 1; fi
touch dist/.env
if bash "$root/Resources/package.sh" web "$sandbox/out" true dist ''; then exit 1; fi
rmdir out/stage
rm dist/.env
bash "$root/Resources/package.sh" web "$sandbox/out" true dist ''
if install_build web 000 "$LIVE" '' '' ''; then exit 1; fi
[[ $(cat public/index.html) = 'old index' ]]
echo 'new jar' > out/stage/app.jar
archive
touch home/fail
if install_build grades "$digest" "$LIVE" "$JAR" seven-dg http://127.0.0.1/ grades.example.org; then exit 1; fi
[[ $(cat test.jar) = 'old jar' && $(cat public/index.html) = 'old index' && ! -f public/assets/more.js ]]
[[ $(cat public/assets/app.js) = 'old js' && $(wc -l < home/restarts) -eq 2 ]]
install_build grades "$digest" "$LIVE" "$JAR" seven-dg http://127.0.0.1/ grades.example.org
[[ $(cat test.jar) = 'new jar' && $(cat public/index.html) = 'new index' && -f public/assets/more.js ]]
[[ $(cat public/.env) = protected ]]
install_build web "$digest" "$LIVE" '' '' ''
mkdir custom out2
echo 'echo installed > "$HOME/result"' > custom/install.sh
bash "$root/Resources/package.sh" custom "$sandbox/out2" true custom ''
digest=$(shasum -a 256 out2/bundle.tgz | cut -d ' ' -f1)
bash "$root/Resources/remote.sh" custom "$digest" '' '' '' '' < out2/bundle.tgz
[[ $(cat home/result) = installed ]]
echo "PASS build failure, .env exclusion, checksum, restart rollback, grades, web, custom"
