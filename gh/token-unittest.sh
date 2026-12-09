#!/bin/bash
#
# Tests for token.sh. Run from anywhere on a Mac:
#
#   bash gh/token-unittest.sh            every test
#   bash gh/token-unittest.sh version    only tests whose name contains "version"
#
# Two kinds:
# - Unit tests call token.sh's own functions, pulled out of it with sed (running the
#   script itself would run `main`).
# - Script tests run token.sh against fake gh, brew, open, pbcopy, pbpaste, nohup,
#   uname and mdfind on the PATH, inside `script` (a pseudo-terminal), so its
#   questions, which read /dev/tty, can be answered. Nothing real is installed, opened
#   or copied, and your clipboard is left alone.
#
# Works with the bash 3.2 that comes with macOS.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/token.sh"
TOKEN="gho_FAKE123"
ROOT=""

# MARK: Checks

passed=0
failed=0
failures=""
current=""

pass() { passed=$((passed + 1)); }

skipped=0
skip_reason=""
skip() {
    skipped=$((skipped + 1))
    skip_reason="$1"
}

# This test's failed checks, shown under its result line.
test_failures=""
fail_test() {
    failed=$((failed + 1))
    failures="$failures\n  $current: $1"
    test_failures="$test_failures\n    ✗ $1"
}

# Seconds since the epoch, to the millisecond (bash 3.2 has no $EPOCHREALTIME).
now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }

expect() { # description, [!] command...
    local description="$1"; shift
    if [ "${1:-}" = "!" ]; then
        shift
        if "$@"; then fail_test "$description"; else pass; fi
    elif "$@"; then pass; else fail_test "$description"; fi
}

expect_equal() { # description, expected, actual
    if [ "$2" = "$3" ]; then pass; else fail_test "$1 (expected '$2', got '$3')"; fi
}

# MARK: Unit tests: token.sh's functions

# Defines the named functions from token.sh in this shell.
load_functions() {
    local name
    for name in "$@"; do
        eval "$(awk -v start="$name() {" 'index($0, start) == 1 { on = 1 } on { print } on && /^}$/ { exit }' "$SCRIPT")"
    done
}

# The settings at the top of token.sh, without running anything else.
load_settings() {
    eval "$(grep -E '^(BUNDLE_ID|MIN_PRZZZ_VERSION|WEBSITE|HOMEBREW_INSTALL_URL|BREW_LOCATIONS|DEVICE_URL|CLIPBOARD_SECONDS)=' "$SCRIPT")"
}

at_least() { (load_functions version_at_least; version_at_least "$1" "$2"); }

test_version_same_is_enough() { expect "1.2.0 >= 1.2.0" at_least 1.2.0 1.2.0; }
test_version_newer_patch() { expect "1.2.1 >= 1.2.0" at_least 1.2.1 1.2.0; }
test_version_newer_minor() { expect "1.3.0 >= 1.2.0" at_least 1.3.0 1.2.0; }
test_version_newer_major() { expect "2.0.0 >= 1.2.0" at_least 2.0.0 1.2.0; }
test_version_compares_by_number_not_text() { expect "1.10.0 >= 1.9.0" at_least 1.10.0 1.9.0; }
test_version_missing_parts_count_as_zero() { expect "1.2 >= 1.2.0" at_least 1.2 1.2.0; }
test_version_missing_parts_needed_count_as_zero() { expect "1.2.0 >= 1.2" at_least 1.2.0 1.2; }
test_version_fourth_part() { expect "1.2.0.1 >= 1.2.0" at_least 1.2.0.1 1.2.0; }
test_version_leading_zeros_are_decimal() { expect "01.02.08 >= 1.2.0" at_least 01.02.08 1.2.0; }
test_version_suffix_is_ignored() { expect "1.2.0-beta >= 1.2.0" at_least 1.2.0-beta 1.2.0; }
test_version_older_patch() { expect "1.1.9 < 1.2.0" ! at_least 1.1.9 1.2.0; }
test_version_older_minor() { expect "1.1 < 1.2.0" ! at_least 1.1 1.2.0; }
test_version_older_major() { expect "0.9.9 < 1.2.0" ! at_least 0.9.9 1.2.0; }
test_version_nine_is_older_than_ten() { expect "1.9.0 < 1.10.0" ! at_least 1.9.0 1.10.0; }
test_version_empty_is_too_old() { expect "'' < 1.2.0" ! at_least "" 1.2.0; }
test_version_zero_is_too_old() { expect "0 < 1.2.0" ! at_least 0 1.2.0; }

# parse_arguments in a subshell, printing what it set: mode|organisation|app_path.
parsed() {
    (
        mode="token"; organisation=""; app_path=""
        load_functions parse_arguments usage say
        parse_arguments "$@" >/dev/null
        printf '%s|%s|%s' "$mode" "$organisation" "$app_path"
    )
}

parse_status() {
    (
        mode="token"; organisation=""; app_path=""
        load_functions parse_arguments usage say
        parse_arguments "$@" >/dev/null
    )
    echo $?
}

test_arguments_none_means_token() { expect_equal "no options" "token||" "$(parsed)"; }
test_arguments_sso_takes_the_organisation() { expect_equal "sso acme" "sso|acme|" "$(parsed sso acme)"; }
test_arguments_sso_allows_hyphens_and_digits() { expect_equal "sso my-org-2" "sso|my-org-2|" "$(parsed sso my-org-2)"; }
test_arguments_reset() { expect_equal "reset" "reset||" "$(parsed reset)"; }
test_arguments_app_path() { expect_equal "--app" "token||/x/PRzzz.app" "$(parsed --app /x/PRzzz.app)"; }
test_arguments_app_path_with_spaces() { expect_equal "--app with spaces" "token||/My Apps/PRzzz.app" "$(parsed --app "/My Apps/PRzzz.app")"; }
test_arguments_sso_then_app() { expect_equal "sso then --app" "sso|acme|/x.app" "$(parsed sso acme --app /x.app)"; }
test_arguments_app_then_sso() { expect_equal "--app then sso" "sso|acme|/x.app" "$(parsed --app /x.app sso acme)"; }
test_arguments_reset_then_app() { expect_equal "reset then --app" "reset||/x.app" "$(parsed reset --app /x.app)"; }
test_arguments_help_exits_0() { expect_equal "--help" 0 "$(parse_status --help)"; }
test_arguments_short_help_exits_0() { expect_equal "-h" 0 "$(parse_status -h)"; }
test_arguments_sso_needs_an_organisation() { expect_equal "sso alone" 2 "$(parse_status sso)"; }
test_arguments_sso_refuses_a_semicolon() { expect_equal "sso 'a;b'" 2 "$(parse_status sso 'a;b')"; }
test_arguments_sso_refuses_spaces() { expect_equal "sso 'a b'" 2 "$(parse_status sso 'a b')"; }
test_arguments_sso_refuses_a_slash() { expect_equal "sso a/b" 2 "$(parse_status sso a/b)"; }
test_arguments_sso_refuses_quotes() { expect_equal "sso a'b" 2 "$(parse_status sso "a'b")"; }
test_arguments_sso_refuses_a_dollar() { expect_equal "sso \$x" 2 "$(parse_status sso '$x')"; }
test_arguments_sso_refuses_an_option_as_organisation() { expect_equal "sso --app" 2 "$(parse_status sso --app)"; }
test_arguments_app_needs_a_path() { expect_equal "--app alone" 2 "$(parse_status --app)"; }
test_arguments_unknown_option() { expect_equal "--frobnicate" 2 "$(parse_status --frobnicate)"; }
test_arguments_unknown_word() { expect_equal "token" 2 "$(parse_status token)"; }

test_plist_value_reads_info_plist() {
    make_root
    make_app 1.2.0
    expect_equal "version" 1.2.0 "$(load_functions plist_value; plist_value "$ROOT/PRzzz.app" CFBundleShortVersionString)"
    expect_equal "bundle ID" com.sushant.przzz "$(load_functions plist_value; plist_value "$ROOT/PRzzz.app" CFBundleIdentifier)"
}

test_plist_value_is_empty_for_a_missing_key() {
    make_root
    make_app 1.2.0
    expect_equal "missing key" "" "$(load_functions plist_value; plist_value "$ROOT/PRzzz.app" NoSuchKey)"
}

test_plist_value_is_empty_without_an_app() {
    make_root
    expect_equal "no app" "" "$(load_functions plist_value; plist_value "$ROOT/Nope.app" CFBundleIdentifier)"
}

test_settings_bundle_id() { load_settings; expect_equal "bundle ID" com.sushant.przzz "$BUNDLE_ID"; }
test_settings_minimum_version() { load_settings; expect_equal "minimum PRzzz" 1.2.0 "$MIN_PRZZZ_VERSION"; }
test_settings_website() { load_settings; expect_equal "website" https://przzz.appzzz.site "$WEBSITE"; }
test_settings_device_page() { load_settings; expect_equal "device page" https://github.com/login/device "$DEVICE_URL"; }
test_settings_homebrew_locations() {
    load_settings
    expect_equal "where Homebrew goes" "/opt/homebrew/bin/brew /usr/local/bin/brew" "$BREW_LOCATIONS"
}
test_settings_clipboard_minute() { load_settings; expect_equal "clipboard seconds" 60 "$CLIPBOARD_SECONDS"; }
test_settings_homebrew_installer_is_homebrews_own() {
    load_settings
    expect_equal "installer" https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh "$HOMEBREW_INSTALL_URL"
}

test_script_is_valid_bash() { expect "bash -n" bash -n "$SCRIPT"; }
test_script_runs_from_main_on_the_last_line() { expect_equal "last line" 'main "$@"' "$(tail -n 1 "$SCRIPT")"; }
test_script_only_calls_main_once() { expect_equal "calls of main" 1 "$(grep -c '^main "\$@"' "$SCRIPT")"; }
test_script_reads_answers_from_the_terminal() {
    expect "every read is from /dev/tty" test -z "$(grep -n 'read -r' "$SCRIPT" | grep -v '/dev/tty' | grep -v '<<<')"
}
test_script_never_echoes_the_token_variable() {
    expect "no output helper is given \$token" \
        test -z "$(grep -nE '(^|[[:space:];])(echo|say|ok|note|warn|detail|heading|command_line) [^|]*\$token' "$SCRIPT")"
}
test_script_avoids_bash_4_features() {
    expect "no associative arrays, mapfile, case changes or &>>" \
        test -z "$(grep -nE 'declare -A|local -A|mapfile|readarray|\$\{[a-z_]+(,,|\^\^)\}|&>>' "$SCRIPT")"
}

# MARK: Script tests: token.sh against fakes

make_root() {
    [ -n "$ROOT" ] && rm -rf "$ROOT"
    ROOT="$(mktemp -d)"
    mkdir -p "$ROOT/bin" "$ROOT/state" "$ROOT/home"
    : >"$ROOT/log"
    : >"$ROOT/clip"
}

# A fake whose body comes from standard input.
write_fake() { # name
    { printf '#!/bin/bash\n'; cat; } >"$ROOT/bin/$1"
    chmod +x "$ROOT/bin/$1"
}

fake() { # name, body
    printf '#!/bin/bash\n%s\n' "$2" >"$ROOT/bin/$1"
    chmod +x "$ROOT/bin/$1"
}

make_app() { # version [bundle ID]
    mkdir -p "$ROOT/PRzzz.app/Contents"
    rm -f "$ROOT/PRzzz.app/Contents/Info.plist"
    /usr/libexec/PlistBuddy \
        -c "Add :CFBundleIdentifier string ${2:-com.sushant.przzz}" \
        -c "Add :CFBundleShortVersionString string $1" \
        "$ROOT/PRzzz.app/Contents/Info.plist" >/dev/null
}

# A Mac with Homebrew and gh signed in, PRzzz 1.2.0 at $ROOT/PRzzz.app.
setup() {
    make_root
    make_app 1.2.0
    touch "$ROOT/state/signed_in"
    write_fake gh <<EOF
S="$ROOT/state"; L="$ROOT/log"
echo "gh \$*" >>"\$L"
case "\$1 \${2:-}" in
    "auth status") [ -f "\$S/signed_in" ] ;;
    "auth token") [ -f "\$S/signed_in" ] && [ ! -f "\$S/no_token" ] && printf '$TOKEN\n' ;;
    "auth login") [ -t 0 ] && echo "login stdin: terminal" >>"\$L" || echo "login stdin: not a terminal" >>"\$L"
                  [ -f "\$S/login_fails" ] && { echo "error connecting to github.com" >&2; exit 1; }
                  echo "! One-time code (AB12-CD34) copied to clipboard"
                  echo "Open this URL to continue in your web browser: https://github.com/login/device"
                  echo \$\$ >"\$S/login_pid"
                  if [ -f "\$S/login_waits" ]; then sleep 30; fi
                  touch "\$S/signed_in" ;;
    "auth logout") [ -f "\$S/logout_fails" ] && exit 1; rm -f "\$S/signed_in" ;;
    "auth refresh") [ -t 0 ] && echo "refresh stdin: terminal" >>"\$L" || echo "refresh stdin: not a terminal" >>"\$L"
                    [ -f "\$S/refresh_fails" ] && { echo "refresh failed" >&2; exit 1; }
                    echo "! One-time code (EF56-GH78) copied to clipboard" ;;
    "api user") [ -f "\$S/signed_in" ] && [ ! -f "\$S/api_fails" ] && echo octocat ;;
    "--version "*) echo "gh version 2.63.0 (2024-11-27)" ;;
esac
EOF
    write_fake brew <<EOF
S="$ROOT/state"; L="$ROOT/log"
case "\$1" in
    shellenv) ;;
    --version) echo "Homebrew 4.4.9" ;;
    install) echo "brew install \$2" >>"\$L"; [ -f "\$S/brew_install_fails" ] && exit 1
             [ -f "\$S/brew_installs_gh" ] && cp "\$S/gh" "$ROOT/bin/gh"; true ;;
esac
EOF
    fake open "echo \"open \$*\" >>\"$ROOT/log\""
    fake pbcopy "cat >\"$ROOT/clip\""
    fake pbpaste "if [ -f \"$ROOT/state/other\" ]; then printf other; else cat \"$ROOT/clip\"; fi"
    # The real nohup, so the job outlives the script; it only runs when asked to.
    fake nohup "echo \"nohup \$*\" >>\"$ROOT/log\"; [ -f \"$ROOT/state/run_nohup\" ] || exit 0; exec /usr/bin/nohup \"\$@\""
    # The clipboard job counts with seq: two seconds instead of sixty.
    fake seq 'echo 1; echo 2'
    # Homebrew's installer: puts brew where the script looks (PRZZZ_BREW_LOCATIONS).
    write_fake curl <<EOF
echo "curl \$*" >>"$ROOT/log"
cat <<'INSTALLER'
echo "fake homebrew installer"
echo "homebrew installer ran" >>"$ROOT/log"
[ -f "$ROOT/state/brew_installer_fails" ] && exit 1
mkdir -p "$ROOT/homebrew/bin"
cp "$ROOT/state/brew" "$ROOT/homebrew/bin/brew"
INSTALLER
EOF
    # Terminal, through AppleScript: a "window" runs its command in the background,
    # its output going to \$ROOT/window.
    write_fake osascript <<EOF
S="$ROOT/state"; L="$ROOT/log"
script="\$(cat)"; shift
case "\$script" in
    *"tty of t"*) echo 100 ;;
    *"do script"*)
        [ -f "\$S/no_window" ] && exit 1
        echo "osascript new window: \$1" >>"\$L"
        [ -f "\$S/window_closed" ] || { /bin/bash -c "\$1" </dev/null >>"$ROOT/window" 2>&1 & }
        echo 200 ;;
    *"exists window"*) if [ -f "\$S/window_closed" ]; then echo false; else echo true; fi ;;
    *"close window"*) echo "osascript close window \$1" >>"\$L" ;;
    *"set index"*) echo "osascript come back to window \$1" >>"\$L" ;;
esac
EOF
    # Spotlight finds nothing unless told to.
    fake mdfind "cat \"$ROOT/state/mdfind\" 2>/dev/null; true"
}

no_brew() {
    mv "$ROOT/bin/brew" "$ROOT/state/brew"
}

no_gh() {
    cp "$ROOT/bin/gh" "$ROOT/state/gh"
    rm "$ROOT/bin/gh"
}

# Runs token.sh with these options, typing $INPUT (default: Return) once it's waiting.
# Hang-ups are ignored, as in a Terminal window that stays open.
#
# The input stays open until token.sh ends: closing it is Ctrl-D, which cancels at a
# prompt the run hasn't reached yet, and `script` itself only ends once its input does.
# token.sh runs in place of the shell that writes its process ID, so Ctrl-C reaches it,
# and Ctrl-C is set back to normal first: this runs in the background, and bash starts
# background jobs with it ignored, which a script can't then trap.
#
# A run still going after $LIMIT seconds (default 15), waiting at a prompt no input
# answered, is stopped, with "timeout" as its status, so one test can't hang the rest.
run() {
    local input="${INPUT-\n}" limit="${LIMIT:-15}" pid waited=0
    rm -f "$ROOT/pid"
    (
        sleep "${DELAY:-0.5}"; printf "$input"
        until [ -s "$ROOT/pid" ]; do sleep 0.1; done
        while kill -0 "$(cat "$ROOT/pid")" 2>/dev/null; do sleep 0.1; done
    ) |
        script -q /dev/null env -i HOME="$ROOT/home" TERM=xterm ${COLOUR:-NO_COLOR=1} \
            TERM_PROGRAM="${TERMINAL_APP:-}" PRZZZ_BREW_LOCATIONS="$ROOT/homebrew/bin/brew" \
            PATH="$ROOT/bin:/usr/bin:/bin:/usr/sbin" PID_FILE="$ROOT/pid" \
            /usr/bin/perl -e '$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec @ARGV' \
            /bin/bash -c 'trap "" HUP; echo $$ >"$PID_FILE"; exec /bin/bash "$0" "$@"' "$SCRIPT" "$@" >"$ROOT/out" 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        if [ "$waited" -ge $((limit * 10)) ]; then
            pkill -f "$ROOT/" 2>/dev/null
            kill "$(cat "$ROOT/pid" 2>/dev/null)" "$pid" 2>/dev/null
            wait "$pid" 2>/dev/null
            echo timeout >"$ROOT/status"
            sleep 0.3
            return
        fi
        sleep 0.1; waited=$((waited + 1))
    done
    wait "$pid"
    echo $? >"$ROOT/status"
    sleep 0.3
}

out() { tr -d '\r' <"$ROOT/out"; }
log() { cat "$ROOT/log"; }
clip() { cat "$ROOT/clip"; }
status() { cat "$ROOT/status"; }
shows() { out | grep -qF -- "$1"; }
logged() { log | grep -qF -- "$1"; }
copied_token() { [ "$(clip)" = "$TOKEN" ]; }
nothing_copied() { [ ! -s "$ROOT/clip" ]; }
app_opened() { logged "open $ROOT/PRzzz.app"; }

test_run_all_set_copies_the_token() { setup; run --app "$ROOT/PRzzz.app"; expect "token copied" copied_token; }
test_run_copies_exactly_the_token() {
    setup; run --app "$ROOT/PRzzz.app"
    expect_equal "bytes copied (no newline)" ${#TOKEN} "$(wc -c <"$ROOT/clip" | tr -d ' ')"
}
test_run_all_set_opens_the_app() { setup; run --app "$ROOT/PRzzz.app"; expect "PRzzz opened" app_opened; }
test_run_all_set_exits_0() { setup; run --app "$ROOT/PRzzz.app"; expect_equal "exit status" 0 "$(status)"; }
test_run_never_shows_the_token() { setup; run --app "$ROOT/PRzzz.app"; expect "token not in output" ! shows "$TOKEN"; }
test_run_shows_the_login() { setup; run --app "$ROOT/PRzzz.app"; expect "signed in as @octocat" shows "signed in as @octocat"; }
test_run_shows_the_mac_version() { setup; run --app "$ROOT/PRzzz.app"; expect "macOS version" shows "✓ macOS $(sw_vers -productVersion)"; }
test_run_shows_the_przzz_version() { setup; run --app "$ROOT/PRzzz.app"; expect "PRzzz version" shows "✓ PRzzz 1.2.0"; }
test_run_shows_the_homebrew_version() { setup; run --app "$ROOT/PRzzz.app"; expect "Homebrew version" shows "✓ Homebrew 4.4.9"; }
test_run_shows_the_gh_version() { setup; run --app "$ROOT/PRzzz.app"; expect "gh version" shows "✓ GitHub CLI 2.63.0"; }
test_run_asks_for_return_before_copying() { setup; run --app "$ROOT/PRzzz.app"; expect "prompt" shows "Press Return to copy your GitHub token and return to PRzzz."; }
test_run_says_it_copied() { setup; run --app "$ROOT/PRzzz.app"; expect "copied message" shows "✓ Copied. PRzzz is signing you in."; }
test_run_mentions_the_clipboard_minute() { setup; run --app "$ROOT/PRzzz.app"; expect "60 seconds" shows "cleared from the clipboard in 60 seconds"; }
test_run_signed_in_doesnt_sign_in_again() {
    setup; run --app "$ROOT/PRzzz.app"
    expect "no login" ! logged "gh auth login"
    expect "no refresh" ! logged "gh auth refresh"
    expect "no logout" ! logged "gh auth logout"
}
test_run_signed_out_signs_in_on_the_web() {
    setup; rm "$ROOT/state/signed_in"; INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "gh auth login --web" logged "gh auth login --hostname github.com --web"
    expect "then copies" copied_token
}
signed_out() { setup; rm "$ROOT/state/signed_in"; }

test_run_sign_in_says_https_so_gh_doesnt_ask() {
    signed_out; INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "--git-protocol https" logged "gh auth login --hostname github.com --web --git-protocol https"
}
test_run_sign_in_isnt_given_the_terminal_so_gh_asks_nothing() {
    signed_out; INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "gh's input isn't a terminal" logged "login stdin: not a terminal"
}
test_run_sign_in_shows_the_code() {
    signed_out; INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "code" shows "Your one-time code: AB12-CD34"
}
test_run_sign_in_says_the_code_is_on_the_clipboard() {
    signed_out; INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "clipboard" shows "It’s on your clipboard."
}
test_run_sign_in_asks_before_opening_the_browser() {
    signed_out; INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "prompt" shows "Press Return to open GitHub in your browser"
}
test_run_sign_in_opens_the_device_page() {
    signed_out; INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "device page" logged "open https://github.com/login/device"
}
test_run_ctrl_d_at_the_browser_prompt_cancels() {
    signed_out; INPUT='\004' run --app "$ROOT/PRzzz.app"
    expect "cancelled" shows "Cancelled. Nothing was copied."
    expect "no device page" ! logged "open https://github.com/login/device"
    expect "nothing copied" nothing_copied
}
test_run_no_answer_leaves_it_waiting() {
    signed_out; INPUT='' DELAY=0 LIMIT=4 run --app "$ROOT/PRzzz.app"
    expect "nothing ran past the prompt" ! logged "open https://github.com/login/device"
}
test_run_sign_in_waits_for_approval() {
    signed_out; INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "waiting" shows "Waiting for you to approve the GitHub CLI"
}
test_run_sign_in_hides_ghs_own_messages() {
    signed_out; INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "gh's line not repeated" ! shows "Open this URL to continue"
}
test_run_sign_in_that_fails_at_once_shows_why() {
    signed_out; touch "$ROOT/state/login_fails"; INPUT='\n' run --app "$ROOT/PRzzz.app"
    expect "gh's error" shows "error connecting to github.com"
    expect "no browser prompt" ! shows "Press Return to open GitHub"
}
test_run_ctrl_c_while_signing_in_stops_gh() {
    signed_out; touch "$ROOT/state/login_waits"; DELAY=2 INPUT='\003' run --app "$ROOT/PRzzz.app"
    expect "cancelled" shows "Cancelled. Nothing was copied."
    expect "gh stopped" ! kill -0 "$(cat "$ROOT/state/login_pid")" 2>/dev/null
}

test_run_failed_login_copies_nothing() {
    setup; rm "$ROOT/state/signed_in"; touch "$ROOT/state/login_fails"
    INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "says why" shows "didn’t sign in"
    expect "nothing copied" nothing_copied
    expect "back to PRzzz" app_opened
    expect_equal "exit status" 1 "$(status)"
}
test_run_token_that_doesnt_work_copies_nothing() {
    setup; touch "$ROOT/state/api_fails"
    INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "says the token doesn't work" shows "token doesn’t work with GitHub"
    expect "suggests reset" shows "\`reset\`"
    expect "nothing copied" nothing_copied
}
test_run_no_token_copies_nothing() {
    setup; touch "$ROOT/state/no_token"
    INPUT='\n\n' run --app "$ROOT/PRzzz.app"
    expect "says there's no token" shows "has no token"
    expect "nothing copied" nothing_copied
}

test_run_sso_opens_the_organisation() { setup; INPUT='\n\n\n' run sso acme --app "$ROOT/PRzzz.app"; expect "SSO page" logged "open https://github.com/orgs/acme/sso"; }
test_run_sso_refreshes_the_token() { setup; INPUT='\n\n\n' run sso acme --app "$ROOT/PRzzz.app"; expect "gh auth refresh" logged "gh auth refresh --hostname github.com"; }
test_run_sso_opens_the_page_before_refreshing() {
    setup; INPUT='\n\n\n' run sso acme --app "$ROOT/PRzzz.app"
    expect_equal "order" "open https://github.com/orgs/acme/sso,gh auth refresh --hostname github.com,open https://github.com/login/device" \
        "$(log | grep -E '^open https|^gh auth refresh' | tr '\n' ',' | sed 's/,$//')"
}
test_run_sso_copies_the_new_token() { setup; INPUT='\n\n\n' run sso acme --app "$ROOT/PRzzz.app"; expect "token copied" copied_token; }
test_run_sso_names_the_organisation() { setup; INPUT='\n\n\n' run sso acme --app "$ROOT/PRzzz.app"; expect "heading" shows "Sign in to acme"; }
test_run_sso_refresh_isnt_given_the_terminal_so_gh_asks_nothing() {
    setup; INPUT='\n\n\n' run sso acme --app "$ROOT/PRzzz.app"
    expect "gh's input isn't a terminal" logged "refresh stdin: not a terminal"
}
test_run_sso_refresh_shows_the_code() {
    setup; INPUT='\n\n\n' run sso acme --app "$ROOT/PRzzz.app"
    expect "code" shows "Your one-time code: EF56-GH78"
}
test_run_sso_refresh_opens_the_device_page() {
    setup; INPUT='\n\n\n' run sso acme --app "$ROOT/PRzzz.app"
    expect "device page" logged "open https://github.com/login/device"
}
test_run_sso_failed_refresh_shows_why() {
    setup; touch "$ROOT/state/refresh_fails"
    INPUT='\n\n' run sso acme --app "$ROOT/PRzzz.app"
    expect "gh's error" shows "refresh failed"
}
test_run_sso_signed_out_signs_in_instead() {
    setup; rm "$ROOT/state/signed_in"
    INPUT='\n\n\n' run sso acme --app "$ROOT/PRzzz.app"
    expect "login" logged "gh auth login"
    expect "no refresh" ! logged "gh auth refresh"
}
test_run_sso_failed_refresh_copies_nothing() {
    setup; touch "$ROOT/state/refresh_fails"
    INPUT='\n\n' run sso acme --app "$ROOT/PRzzz.app"
    expect "says why" shows "didn’t get a new token"
    expect "nothing copied" nothing_copied
}

test_run_reset_signs_out_then_in() {
    setup; INPUT='\n\n\n' run reset --app "$ROOT/PRzzz.app"
    expect_equal "order" "gh auth logout,gh auth login" \
        "$(log | grep -E '^gh auth (logout|login)' | cut -d' ' -f1-3 | tr '\n' ',' | sed 's/,$//')"
}
test_run_reset_copies_the_new_token() { setup; INPUT='\n\n\n' run reset --app "$ROOT/PRzzz.app"; expect "token copied" copied_token; }
test_run_reset_mentions_single_sign_on() { setup; INPUT='\n\n\n' run reset --app "$ROOT/PRzzz.app"; expect "SSO reminder" shows "sign in to it in your browser first"; }
test_run_reset_signed_out_only_signs_in() {
    setup; rm "$ROOT/state/signed_in"
    INPUT='\n\n\n' run reset --app "$ROOT/PRzzz.app"
    expect "no logout" ! logged "gh auth logout"
    expect "login" logged "gh auth login"
}
test_run_reset_failed_logout_copies_nothing() {
    setup; touch "$ROOT/state/logout_fails"
    INPUT='\n\n\n' run reset --app "$ROOT/PRzzz.app"
    expect "says why" shows "didn’t sign out"
    expect "nothing copied" nothing_copied
}

test_run_old_przzz_is_refused() { setup; make_app 1.1.0; run --app "$ROOT/PRzzz.app"; expect "too old" shows "PRzzz 1.1.0 is too old for this. Update PRzzz to 1.2.0 or later"; }
test_run_old_przzz_opens_the_website() { setup; make_app 1.1.0; run --app "$ROOT/PRzzz.app"; expect "website" logged "open https://przzz.appzzz.site"; }
test_run_old_przzz_copies_nothing() { setup; make_app 1.1.0; run --app "$ROOT/PRzzz.app"; expect "nothing copied" nothing_copied; }
test_run_old_przzz_exits_1() { setup; make_app 1.1.0; run --app "$ROOT/PRzzz.app"; expect_equal "exit status" 1 "$(status)"; }
test_run_old_przzz_installs_nothing() {
    setup; make_app 1.1.0; rm "$ROOT/state/signed_in"; run --app "$ROOT/PRzzz.app"
    expect "no gh calls" ! logged "gh "
}
test_run_przzz_without_a_version_is_refused() {
    setup
    /usr/libexec/PlistBuddy -c "Delete :CFBundleShortVersionString" "$ROOT/PRzzz.app/Contents/Info.plist"
    run --app "$ROOT/PRzzz.app"
    expect "too old" shows "is too old"
}
test_run_newer_przzz_is_fine() { setup; make_app 1.10.0; run --app "$ROOT/PRzzz.app"; expect "token copied" copied_token; }
test_run_app_path_with_a_trailing_slash() { setup; run --app "$ROOT/PRzzz.app/"; expect "token copied" copied_token; }
test_run_app_path_with_spaces() {
    setup; mkdir -p "$ROOT/My Apps"; mv "$ROOT/PRzzz.app" "$ROOT/My Apps/"
    run --app "$ROOT/My Apps/PRzzz.app"
    expect "token copied" copied_token
    expect "that copy opened" logged "open $ROOT/My Apps/PRzzz.app"
}
test_run_missing_app_path() {
    setup; run --app "$ROOT/Nope.app"
    expect "says so" shows "There’s no app at $ROOT/Nope.app"
    expect_equal "exit status" 1 "$(status)"
    expect "nothing copied" nothing_copied
}

# Without --app, PRzzz is looked for in /Applications first; these only run on a Mac
# where it isn't installed there.
przzz_in_applications() { [ -e /Applications/PRzzz.app ]; }

test_run_finds_przzz_in_home_applications() {
    przzz_in_applications && { skip "PRzzz is in /Applications"; return; }
    setup; mkdir -p "$ROOT/home/Applications"; mv "$ROOT/PRzzz.app" "$ROOT/home/Applications/"
    run
    expect "token copied" copied_token
    expect "opened by bundle ID" logged "open -b com.sushant.przzz"
}
test_run_finds_przzz_through_spotlight() {
    przzz_in_applications && { skip "PRzzz is in /Applications"; return; }
    setup; echo "$ROOT/PRzzz.app" >"$ROOT/state/mdfind"
    run
    expect "token copied" copied_token
    expect "shows where" shows "$ROOT/PRzzz.app"
}
test_run_ignores_another_app_named_przzz() {
    przzz_in_applications && { skip "PRzzz is in /Applications"; return; }
    setup; mkdir -p "$ROOT/home/Applications"; mv "$ROOT/PRzzz.app" "$ROOT/home/Applications/"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.example.other" "$ROOT/home/Applications/PRzzz.app/Contents/Info.plist"
    run
    expect "not installed" shows "PRzzz isn’t installed."
}
test_run_przzz_not_installed() {
    przzz_in_applications && { skip "PRzzz is in /Applications"; return; }
    setup; rm -rf "$ROOT/PRzzz.app"
    run
    expect "says so" shows "PRzzz isn’t installed."
    expect "website" logged "open https://przzz.appzzz.site"
    expect "nothing copied" nothing_copied
    expect_equal "exit status" 1 "$(status)"
}

test_run_no_gh_offers_to_install_it() { setup; no_gh; INPUT='n\n\n' run --app "$ROOT/PRzzz.app"; expect "offer" shows "Install it now? [y/N]"; }
test_run_no_gh_shows_the_command() { setup; no_gh; INPUT='n\n\n' run --app "$ROOT/PRzzz.app"; expect "brew install gh shown" shows "\$ brew install gh"; }
test_run_no_gh_declined() {
    setup; no_gh; INPUT='n\n\n' run --app "$ROOT/PRzzz.app"
    expect "nothing installed" ! logged "brew install"
    expect "nothing copied" nothing_copied
    expect "back to PRzzz" app_opened
    expect_equal "exit status" 1 "$(status)"
}
test_run_no_gh_just_return_means_no() { setup; no_gh; INPUT='\n\n' run --app "$ROOT/PRzzz.app"; expect "nothing installed" ! logged "brew install"; }
test_run_no_gh_yes_installs_it() {
    setup; no_gh; touch "$ROOT/state/brew_installs_gh"
    INPUT='y\n\n' run --app "$ROOT/PRzzz.app"
    expect "brew install gh" logged "brew install gh"
    expect "then copies" copied_token
}
test_run_no_gh_full_yes_installs_it() {
    setup; no_gh; touch "$ROOT/state/brew_installs_gh"
    INPUT='YES\n\n' run --app "$ROOT/PRzzz.app"
    expect "brew install gh" logged "brew install gh"
}
test_run_no_gh_failed_install() {
    setup; no_gh; touch "$ROOT/state/brew_install_fails"
    INPUT='y\n\n' run --app "$ROOT/PRzzz.app"
    expect "says why" shows "didn’t install"
    expect "nothing copied" nothing_copied
}

# Homebrew missing. In Terminal (TERMINAL_APP=Apple_Terminal) installs get a window of
# their own; elsewhere they run in the same window.
in_terminal() { TERMINAL_APP=Apple_Terminal "$@"; }
window() { tr -d '\r' <"$ROOT/window" 2>/dev/null; }

test_run_no_brew_offers_to_install_it() { setup; no_brew; INPUT='n\n\n' run --app "$ROOT/PRzzz.app"; expect "offer" shows "Install Homebrew now? [y/N]"; }
test_run_no_brew_mentions_the_command_line_tools() { setup; no_brew; INPUT='n\n\n' run --app "$ROOT/PRzzz.app"; expect "CLT" shows "Command Line Tools"; }
test_run_no_brew_shows_homebrews_command() {
    setup; no_brew; INPUT='n\n\n' run --app "$ROOT/PRzzz.app"
    expect "installer command" shows "\$ /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
}
test_run_no_brew_declined() {
    setup; no_brew; INPUT='n\n\n' run --app "$ROOT/PRzzz.app"
    expect "says why" shows "The GitHub CLI needs installing first."
    expect "nothing downloaded" ! logged "curl "
    expect "nothing copied" nothing_copied
    expect "back to PRzzz" app_opened
    expect_equal "exit status" 1 "$(status)"
}
test_run_no_brew_yes_installs_it_here() {
    setup; no_brew; INPUT='y\n\n' run --app "$ROOT/PRzzz.app"
    expect "installer ran" logged "homebrew installer ran"
    expect "its output here" shows "fake homebrew installer"
    expect "installed" shows "✓ Homebrew installed"
    expect "then copies" copied_token
}
test_run_no_brew_install_here_doesnt_open_a_window() {
    setup; no_brew; INPUT='y\n\n' run --app "$ROOT/PRzzz.app"
    expect "no window" ! logged "osascript new window"
}
test_run_no_brew_failed_install_here() {
    setup; no_brew; touch "$ROOT/state/brew_installer_fails"
    INPUT='y\n\n' run --app "$ROOT/PRzzz.app"
    expect "says why" shows "Homebrew didn’t install. Its messages above say why."
    expect "nothing copied" nothing_copied
}
test_run_terminal_installs_homebrew_in_a_new_window() {
    setup; no_brew; INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "new window" logged "osascript new window: /bin/bash "
    expect "installer ran" logged "homebrew installer ran"
}
test_run_terminal_says_where_the_install_is() {
    setup; no_brew; INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "message" shows "Installing Homebrew in a new Terminal window. Follow its steps there."
}
test_run_terminal_shows_dots_while_waiting() {
    setup; no_brew; INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    # (The pseudo-terminal may echo control characters between them.)
    expect "Waiting, then dots" grep -qE 'Waiting .*\.' "$ROOT/out"
}
test_run_terminal_keeps_the_installers_output_in_its_window() {
    setup; no_brew; INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "not in the first window" ! shows "fake homebrew installer"
    expect "in the new one" window_has "fake homebrew installer"
}
window_has() { window | grep -qF -- "$1"; }
test_run_terminal_window_says_what_its_installing() {
    setup; no_brew; INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "heading" window_has "PRzzz: installing Homebrew."
}
test_run_terminal_closes_the_window_when_done() {
    setup; no_brew; INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "closed" logged "osascript close window 200"
}
test_run_terminal_comes_back_to_the_first_window() {
    setup; no_brew; INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "came back" logged "osascript come back to window 100"
}
test_run_terminal_carries_on_after_installing() {
    setup; no_brew; INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "installed" shows "✓ Homebrew installed"
    expect "then copies" copied_token
}
test_run_terminal_failed_install() {
    setup; no_brew; touch "$ROOT/state/brew_installer_fails"
    INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "says where" shows "Homebrew didn’t install. Its messages are in the other Terminal window."
    expect "nothing copied" nothing_copied
}
test_run_terminal_failed_install_leaves_its_window_open() {
    setup; no_brew; touch "$ROOT/state/brew_installer_fails"
    INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "not closed" ! logged "osascript close window"
    expect "came back" logged "osascript come back to window 100"
    expect "window says so" window_has "Homebrew didn’t install."
}
test_run_terminal_window_closed_before_it_finished() {
    setup; no_brew; touch "$ROOT/state/window_closed"
    INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "says so" shows "The other Terminal window was closed before Homebrew finished installing."
    expect "nothing copied" nothing_copied
}
test_run_terminal_without_a_window_installs_here() {
    setup; no_brew; touch "$ROOT/state/no_window"
    INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "here" shows "Installing Homebrew:"
    expect "installer ran" logged "homebrew installer ran"
    expect "then copies" copied_token
}
test_run_terminal_installs_gh_in_a_new_window() {
    setup; no_gh; touch "$ROOT/state/brew_installs_gh"
    INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "says so" shows "Installing the GitHub CLI in a new Terminal window."
    expect "brew install gh" logged "brew install gh"
    expect "installed" shows "✓ GitHub CLI installed"
}
test_run_terminal_failed_gh_install() {
    setup; no_gh; touch "$ROOT/state/brew_install_fails"
    INPUT='y\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect "says where" shows "The GitHub CLI didn’t install. Its messages are in the other Terminal window."
}
test_run_terminal_installs_homebrew_then_gh() {
    setup; no_brew; no_gh; touch "$ROOT/state/brew_installs_gh"
    INPUT='y\ny\n\n' in_terminal run --app "$ROOT/PRzzz.app"
    expect_equal "two windows" 2 "$(log | grep -c 'osascript new window')"
    expect "then copies" copied_token
}

test_run_not_a_mac() {
    setup; fake uname 'echo Linux'
    run --app "$ROOT/PRzzz.app"
    expect "says so" shows "isn’t one"
    expect_equal "exit status" 1 "$(status)"
    expect "nothing else happened" test ! -s "$ROOT/log"
}

test_run_ctrl_c_copies_nothing() {
    setup; INPUT='\003' run --app "$ROOT/PRzzz.app"
    expect "cancelled" shows "Cancelled. Nothing was copied."
    expect "nothing copied" nothing_copied
    expect "PRzzz not opened" ! app_opened
}

test_run_bad_option_prints_usage() {
    setup; run --frobnicate
    expect "usage" shows "Usage: token.sh"
    expect_equal "exit status" 2 "$(status)"
    expect "nothing happened" test ! -s "$ROOT/log"
}

test_run_colours_in_a_terminal() { setup; COLOUR=X=1 run --app "$ROOT/PRzzz.app"; expect "ANSI green" grep -q $'\033\\[32m' "$ROOT/out"; }
test_run_no_colours_with_no_color() { setup; run --app "$ROOT/PRzzz.app"; expect "no ANSI" ! grep -q $'\033\\[' "$ROOT/out"; }

test_run_half_download_does_nothing() {
    setup
    local lines
    lines=$(wc -l <"$SCRIPT")
    head -n $((lines / 2)) "$SCRIPT" >"$ROOT/half.sh"
    (sleep 0.5; printf '\n') | script -q /dev/null env -i PATH="$ROOT/bin:/usr/bin:/bin" \
        /bin/bash "$ROOT/half.sh" --app "$ROOT/PRzzz.app" >"$ROOT/out" 2>&1
    expect "nothing ran" test ! -s "$ROOT/log"
    expect "nothing printed" ! shows "PRzzz"
}

test_run_clipboard_job_starts() { setup; run --app "$ROOT/PRzzz.app"; expect "nohup" logged "nohup /bin/bash -c"; }
test_run_clipboard_job_gets_a_fingerprint_not_the_token() {
    setup; run --app "$ROOT/PRzzz.app"
    expect "token not passed" ! logged "$TOKEN"
    expect "SHA-256 passed" logged "$(printf '%s' "$TOKEN" | shasum -a 256)"
}
test_run_clipboard_job_waits_a_minute() { setup; run --app "$ROOT/PRzzz.app"; expect "60 seconds" logged "przzz-clipboard 60 "; }
test_run_clipboard_job_clears_the_token() {
    setup; touch "$ROOT/state/run_nohup"
    run --app "$ROOT/PRzzz.app"; sleep 3
    expect "cleared" nothing_copied
}
test_run_clipboard_job_leaves_other_copies() {
    setup; touch "$ROOT/state/run_nohup" "$ROOT/state/other"
    run --app "$ROOT/PRzzz.app"; sleep 3
    expect "left alone" copied_token
}

# MARK: Running

main() {
    local filter="${1:-}" name started took total_started failed_before timings=""
    if [ -t 1 ]; then green=$'\033[32m'; red=$'\033[31m'; dim=$'\033[2m'; reset=$'\033[0m'
    else green=""; red=""; dim=""; reset=""; fi
    total_started="$(now)"
    for name in $(declare -F | awk '{print $3}' | grep '^test_' | sort); do
        case "$name" in *"$filter"*) ;; *) continue ;; esac
        current="$name"
        test_failures=""; skip_reason=""; failed_before=$failed
        [ -t 1 ] && printf '%s▸ %s%s' "$dim" "$name" "$reset"
        started="$(now)"
        "$name"
        if [ -n "$ROOT" ] && [ "$(cat "$ROOT/status" 2>/dev/null)" = timeout ] && [ "$name" != test_run_no_answer_leaves_it_waiting ]; then
            fail_test "token.sh was still waiting after the time limit (stopped)"
        fi
        took="$(awk -v a="$started" -v b="$(now)" 'BEGIN { printf "%.1f", b - a }')"
        timings="$timings$took $name\n"
        [ -t 1 ] && printf '\r\033[K'
        if [ -n "$skip_reason" ]; then
            printf '%s– %s  skipped: %s%s\n' "$dim" "$name" "$skip_reason" "$reset"
        elif [ "$failed" -gt "$failed_before" ]; then
            printf '%s✗%s %s  %s%ss%s%b\n' "$red" "$reset" "$name" "$dim" "$took" "$reset" "$test_failures"
        else
            printf '%s✓%s %s  %s%ss%s\n' "$green" "$reset" "$name" "$dim" "$took" "$reset"
        fi
    done
    [ -n "$ROOT" ] && rm -rf "$ROOT"

    printf '\nSlowest:\n'
    printf '%b' "$timings" | sort -rn | head -n 5 | sed 's/ /s  /; s/^/  /'
    printf '\n%d checks passed, %d failed, %d tests skipped, in %ss\n' "$passed" "$failed" "$skipped" \
        "$(awk -v a="$total_started" -v b="$(now)" 'BEGIN { printf "%.0f", b - a }')"
    if [ "$failed" -gt 0 ]; then
        printf 'Failed:%b\n' "$failures"
        exit 1
    fi
}

main "$@"
