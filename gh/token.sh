#!/bin/bash
#
# PRzzz: sign in with the GitHub CLI.
#
# Gets the GitHub CLI (gh) ready, then copies its token to the clipboard and brings
# PRzzz back, which signs in with it. PRzzz shows this command with a Copy button:
#
#   /bin/bash -c "$(curl -fsSL https://przzz.appzzz.site/gh/token.sh)"
#
# Options, after a `--`:
#   sso <organisation>   Sign in to the organisation's SAML single sign-on first, then
#                        get gh a new token that can see it.
#   reset                Sign gh out and in again, for a new token.
#   --app <path>         Return to this copy of PRzzz (Xcode builds) instead of the
#                        installed one.
#
# It never shows your token. The source, and its history:
# https://github.com/przzz-app/przzz-app.github.io/blob/main/gh/token.sh
#
# Works with the bash 3.2 that comes with macOS.

# Everything runs from `main`, called on the last line, so a download cut short
# defines functions at most and runs nothing.

set -u
set -o pipefail

BUNDLE_ID="com.sushant.przzz"
# Older versions of PRzzz don't pick the token up the way this script hands it over.
MIN_PRZZZ_VERSION="1.2.0"
WEBSITE="https://przzz.appzzz.site"
HOMEBREW_INSTALL_URL="https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"
# Where Homebrew's installer puts it (Apple silicon, Intel). Tests point this elsewhere.
BREW_LOCATIONS="${PRZZZ_BREW_LOCATIONS:-/opt/homebrew/bin/brew /usr/local/bin/brew}"
# Where the GitHub CLI's one-time code is entered.
DEVICE_URL="https://github.com/login/device"
# How long the token may sit on the clipboard if PRzzz never takes it (see `copy_token`).
CLIPBOARD_SECONDS=60

# Set by `parse_arguments` and `find_przzz`.
mode="token"
organisation=""
app_path=""
przzz_app=""
# gh's sign-in while it waits in the background (`sign_in`).
gh_pid=""
# Homebrew, once found (`find_brew`).
brew_path=""

# MARK: Output

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    bold=$'\033[1m'; dim=$'\033[2m'; red=$'\033[31m'; green=$'\033[32m'
    yellow=$'\033[33m'; blue=$'\033[34m'; reset=$'\033[0m'
else
    bold=""; dim=""; red=""; green=""; yellow=""; blue=""; reset=""
fi

say() { printf '%s\n' "$*"; }
heading() { printf '\n%s%s%s\n' "$bold" "$*" "$reset"; }
ok() { printf '%s✓%s %s\n' "$green" "$reset" "$*"; }
note() { printf '%s→%s %s\n' "$blue" "$reset" "$*"; }
warn() { printf '%s!%s %s\n' "$yellow" "$reset" "$*"; }
detail() { printf '  %s%s%s\n' "$dim" "$*" "$reset"; }
command_line() { printf '  %s$ %s%s\n' "$dim" "$*" "$reset"; }

# Questions are read from the terminal itself, so they work even when the script
# arrives through a pipe. Ctrl-D (no more input) cancels, like Ctrl-C.
wait_for_return() {
    printf '\n%s%s%s ' "$bold" "$1" "$reset"
    read -r _ </dev/tty || on_interrupt
}

# Yes or no, no unless they type y.
ask() {
    local answer
    printf '\n%s%s%s [y/N] ' "$bold" "$1" "$reset"
    read -r answer </dev/tty
    case "$answer" in
        [yY] | [yY][eE][sS]) return 0 ;;
        *) return 1 ;;
    esac
}

# MARK: Stopping

# Something's wrong: say what, copy nothing, and offer to bring PRzzz back (once it's
# known to be installed).
fail() {
    stop_gh
    printf '\n%s✗ %s%s\n' "$red" "$*" "$reset"
    if [ -n "$przzz_app" ]; then
        wait_for_return "Nothing was copied. Press Return to go back to PRzzz."
        open_przzz
    fi
    exit 1
}

on_interrupt() {
    stop_gh
    printf '\n\n%sCancelled. Nothing was copied.%s\n' "$yellow" "$reset"
    exit 130
}

usage() {
    say "Usage: token.sh [sso <organisation> | reset] [--app <path to PRzzz.app>]"
    say "Gets the GitHub CLI ready, copies its token and brings PRzzz back to sign in."
}

parse_arguments() {
    while [ $# -gt 0 ]; do
        case "$1" in
            sso)
                mode="sso"
                organisation="${2:-}"
                # A GitHub login: letters, digits and hyphens.
                case "$organisation" in
                    "" | -* | *[!A-Za-z0-9-]*)
                        usage; exit 2 ;;
                esac
                shift 2 ;;
            reset)
                mode="reset"
                shift ;;
            --app)
                app_path="${2:-}"
                [ -n "$app_path" ] || { usage; exit 2; }
                shift 2 ;;
            -h | --help)
                usage; exit 0 ;;
            *)
                usage; exit 2 ;;
        esac
    done
}

# MARK: Checks

check_mac() {
    if [ "$(uname -s)" != "Darwin" ]; then
        printf '%s✗ This is for PRzzz on a Mac, and this computer isn’t one.%s\n' "$red" "$reset"
        exit 1
    fi
    ok "macOS $(sw_vers -productVersion 2>/dev/null)"
}

# A value from an app's Info.plist, or nothing. (PlistBuddy says "File Doesn't Exist"
# on standard output, so check first.)
plist_value() {
    [ -f "$1/Contents/Info.plist" ] || return 0
    /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null
}

# Whether version $1 is at least $2, number by number (1.10 is newer than 1.9).
version_at_least() {
    local have_parts need_parts i have need
    IFS=. read -r -a have_parts <<<"$1"
    IFS=. read -r -a need_parts <<<"$2"
    for i in 0 1 2 3; do
        have="${have_parts[i]:-0}"; have="${have%%[!0-9]*}"; have="${have:-0}"
        need="${need_parts[i]:-0}"; need="${need%%[!0-9]*}"; need="${need:-0}"
        if [ $((10#$have)) -gt $((10#$need)) ]; then return 0; fi
        if [ $((10#$have)) -lt $((10#$need)) ]; then return 1; fi
    done
    return 0
}

# PRzzz itself, by the path PRzzz gave (`--app`), then in the Applications folders,
# then wherever Spotlight knows of it.
find_przzz() {
    local candidate
    if [ -n "$app_path" ]; then
        candidate="${app_path%/}"
        if [ ! -f "$candidate/Contents/Info.plist" ]; then
            printf '%s✗ There’s no app at %s.%s\n' "$red" "$candidate" "$reset"
            exit 1
        fi
        przzz_app="$candidate"
    else
        for candidate in "/Applications/PRzzz.app" "$HOME/Applications/PRzzz.app"; do
            if [ "$(plist_value "$candidate" CFBundleIdentifier)" = "$BUNDLE_ID" ]; then
                przzz_app="$candidate"
                break
            fi
        done
        if [ -z "$przzz_app" ]; then
            przzz_app="$(mdfind "kMDItemCFBundleIdentifier == '$BUNDLE_ID'" 2>/dev/null | head -n 1)"
        fi
    fi

    if [ -z "$przzz_app" ]; then
        printf '\n%s✗ PRzzz isn’t installed.%s\n' "$red" "$reset"
        detail "Install it, then copy this command from PRzzz’s Settings again."
        wait_for_return "Press Return to open $WEBSITE."
        open "$WEBSITE"
        exit 1
    fi

    local version
    version="$(plist_value "$przzz_app" CFBundleShortVersionString)"
    if ! version_at_least "${version:-0}" "$MIN_PRZZZ_VERSION"; then
        printf '\n%s✗ PRzzz %s is too old for this. Update PRzzz to %s or later,%s\n' "$red" "${version:-?}" "$MIN_PRZZZ_VERSION" "$reset"
        printf '%s  then copy this command from PRzzz again.%s\n' "$red" "$reset"
        detail "$przzz_app"
        wait_for_return "Press Return to open $WEBSITE."
        open "$WEBSITE"
        exit 1
    fi
    ok "PRzzz $version"
    detail "$przzz_app"
}

# Homebrew, which installs the GitHub CLI. A fresh install isn't on the PATH yet,
# so look where its installer puts it too.
find_brew() {
    local brew
    for brew in "$(command -v brew 2>/dev/null)" $BREW_LOCATIONS; do
        if [ -n "$brew" ] && [ -x "$brew" ]; then
            eval "$("$brew" shellenv)"
            brew_path="$brew"
            return 0
        fi
    done
    return 1
}

check_homebrew() {
    if find_brew; then
        ok "Homebrew $(brew --version 2>/dev/null | head -n 1 | sed 's/^Homebrew //')"
        return
    fi
    warn "Homebrew isn’t installed. It installs the GitHub CLI."
    detail "Homebrew’s own installer, from brew.sh. It asks for your Mac password, and"
    detail "installs Apple’s Command Line Tools if they’re missing:"
    command_line "/bin/bash -c \"\$(curl -fsSL $HOMEBREW_INSTALL_URL)\""
    detail "Or install the GitHub CLI yourself from https://cli.github.com, then run this again."
    if ! ask "Install Homebrew now?"; then
        fail "The GitHub CLI needs installing first. Install Homebrew or the GitHub CLI, then run this again."
    fi
    install_tool "Homebrew" "/bin/bash -c \"\$(curl -fsSL $HOMEBREW_INSTALL_URL)\""
    find_brew || fail "Homebrew installed, but it can’t be found. Open a new Terminal window and run this again."
    ok "Homebrew installed"
}

check_gh() {
    if command -v gh >/dev/null 2>&1; then
        ok "GitHub CLI $(gh --version 2>/dev/null | head -n 1 | sed -E 's/^gh version ([^ ]+).*/\1/')"
        return
    fi
    warn "The GitHub CLI (gh) isn’t installed."
    command_line "brew install gh"
    if ! ask "Install it now?"; then
        fail "PRzzz signs in with the GitHub CLI’s token, so it needs installing first."
    fi
    install_tool "the GitHub CLI" "$(printf '%q' "$brew_path") install gh"
    command -v gh >/dev/null 2>&1 || fail "The GitHub CLI installed, but it can’t be found. Open a new Terminal window and run this again."
    ok "GitHub CLI installed"
}

# MARK: Installing

# Runs an install (a shell command): in a Terminal window of its own when this is
# running in Terminal, so its long output and questions (your Mac password) stay out
# of this window, which shows a line of dots until it's done; else right here. Fails,
# copying nothing, if it doesn't finish.
install_tool() {
    local name="$1" command="$2" result=3 Name
    # For the start of a sentence: "the GitHub CLI" becomes "The GitHub CLI".
    Name="$(printf '%s' "${name:0:1}" | tr '[:lower:]' '[:upper:]')${name:1}"
    if [ "${TERM_PROGRAM:-}" = "Apple_Terminal" ]; then
        install_in_new_window "$name" "$command"
        result=$?
    fi
    case "$result" in
        0) return 0 ;;
        1) fail "$Name didn’t install. Its messages are in the other Terminal window." ;;
        2) fail "The other Terminal window was closed before $name finished installing." ;;
    esac
    # Not Terminal, or Terminal wouldn't open a window: here, then.
    note "Installing $name:"
    /bin/bash -c "$command" </dev/tty || fail "$Name didn’t install. Its messages above say why."
}

# AppleScript for Terminal, the script on standard input; its answer on standard output.
terminal_script() {
    osascript - "$@" 2>/dev/null
}

# 0 installed, 1 failed, 2 its window was closed first, 3 no window (install here).
install_in_new_window() {
    local name="$1" command="$2" here there runner status dots=0
    # This window, by its terminal, to come back to.
    here="$(terminal_script "$(tty </dev/tty 2>/dev/null)" <<'APPLESCRIPT'
on run {myTTY}
    tell application "Terminal"
        repeat with w in windows
            repeat with t in tabs of w
                if tty of t is myTTY then return id of w
            end repeat
        end repeat
    end tell
end run
APPLESCRIPT
)"

    runner="$(mktemp -t przzz-install)" || return 3
    status="$(mktemp -t przzz-install-status)" || return 3
    rm -f "$status"
    # The new window runs this. Its exit status goes to $status, even when the window
    # is closed partway (which hangs it up), so this side knows it's over.
    cat >"$runner" <<RUNNER
trap 'echo \$? >$(printf '%q' "$status")' EXIT
trap 'exit 129' HUP INT TERM
printf '\n\033[1mPRzzz: installing %s.\033[0m Follow its steps here.\n\n' $(printf '%q' "$name")
$command
result=\$?
if [ \$result -eq 0 ]; then
    printf '\n\033[32m✓ Done.\033[0m Back to the first window: this one closes itself.\n'
else
    printf '\n\033[31m✗ %s didn’t install.\033[0m The messages above say why. You can close this window.\n' $(printf '%q' "$Name")
fi
exit \$result
RUNNER

    there="$(terminal_script "/bin/bash $(printf '%q' "$runner")" <<'APPLESCRIPT'
on run {theCommand}
    tell application "Terminal"
        do script theCommand
        activate
        return id of front window
    end tell
end run
APPLESCRIPT
)"
    if [ -z "$there" ]; then
        rm -f "$runner"
        return 3
    fi

    note "Installing $name in a new Terminal window. Follow its steps there."
    printf '  %sWaiting%s ' "$dim" "$reset"
    while [ ! -s "$status" ]; do
        sleep 1
        dots=$((dots + 1))
        printf '.'
        [ $((dots % 60)) -eq 0 ] && printf '\n  '
        # Closed some other way, before the trap could say so.
        if [ $((dots % 5)) -eq 0 ] && [ "$(terminal_script "$there" <<'APPLESCRIPT'
on run {windowID}
    tell application "Terminal" to return exists window id (windowID as integer)
end run
APPLESCRIPT
)" = "false" ] && [ ! -s "$status" ]; then
            printf '\n'
            rm -f "$runner"
            come_back "$here"
            return 2
        fi
    done
    printf '\n'
    rm -f "$runner"

    case "$(cat "$status")" in
        0)
            terminal_script "$there" >/dev/null <<'APPLESCRIPT'
on run {windowID}
    tell application "Terminal" to close window id (windowID as integer)
end run
APPLESCRIPT
            rm -f "$status"; come_back "$here"; return 0 ;;
        129)
            rm -f "$status"; come_back "$here"; return 2 ;;
        *)
            rm -f "$status"; come_back "$here"; return 1 ;;
    esac
}

# Brings this window back to the front.
come_back() {
    [ -n "$1" ] || return 0
    terminal_script "$1" >/dev/null <<'APPLESCRIPT'
on run {windowID}
    tell application "Terminal"
        set index of window id (windowID as integer) to 1
        activate
    end tell
end run
APPLESCRIPT
}

is_signed_in() {
    gh auth status --hostname github.com >/dev/null 2>&1
}

# gh's sign-in, without its questions (see `approve_in_browser`).
sign_in() {
    note "Signing the GitHub CLI in to GitHub."
    command_line "gh auth login --hostname github.com --web --git-protocol https"
    approve_in_browser auth login --hostname github.com --web --git-protocol https \
        || fail "The GitHub CLI didn’t sign in. Its messages above say why."
}

# Runs `gh "$@"` (`auth login` or `auth refresh`) with its input not the terminal, so
# gh asks nothing about Git (HTTPS or SSH, and whether to set Git up with your
# credentials; PRzzz only needs the token). It then shows a one-time code, copies it
# and waits for you to approve it on GitHub, without opening the browser. So gh runs
# in the background, writing to a file: once the code is there, it's shown here, and
# Return opens GitHub's page. gh's own messages are shown only if it fails.
approve_in_browser() {
    local output code waited=0
    output="$(mktemp -t przzz-gh)"
    gh "$@" </dev/null >"$output" 2>&1 &
    gh_pid=$!

    # Its code looks like ABCD-1234.
    while :; do
        code="$(grep -oE '[A-Z0-9]{4}-[A-Z0-9]{4}' "$output" | head -n 1)"
        [ -n "$code" ] && break
        if ! kill -0 "$gh_pid" 2>/dev/null || [ "$waited" -ge 30 ]; then
            # It may have written the code just before it finished.
            code="$(grep -oE '[A-Z0-9]{4}-[A-Z0-9]{4}' "$output" | head -n 1)"
            [ -n "$code" ] && break
            stop_gh
            sed 's/^/  /' "$output"; rm -f "$output"
            return 1
        fi
        sleep 1; waited=$((waited + 1))
    done

    say ""
    say "  Your one-time code: $bold$code$reset"
    if grep -q "copied to clipboard" "$output"; then
        detail "It’s on your clipboard."
    fi
    wait_for_return "Press Return to open GitHub in your browser, then paste the code and approve the GitHub CLI."
    open "$DEVICE_URL"
    note "Waiting for you to approve the GitHub CLI in your browser…"
    if ! wait "$gh_pid"; then
        gh_pid=""
        sed 's/^/  /' "$output"; rm -f "$output"
        return 1
    fi
    gh_pid=""
    rm -f "$output"
}

# Stops a sign-in still waiting in the background, if there is one.
stop_gh() {
    if [ -n "$gh_pid" ]; then
        kill "$gh_pid" 2>/dev/null
        gh_pid=""
    fi
}

# MARK: The token

# Single sign-on first, so the token made next can see the organisation.
sign_in_to_organisation() {
    heading "Sign in to $organisation"
    say "$organisation uses SAML single sign-on. Sign in to it in your browser, so the"
    say "new token can see its repositories."
    open "https://github.com/orgs/$organisation/sso"
    wait_for_return "Press Return once you’ve signed in."
    if is_signed_in; then
        note "Getting the GitHub CLI a new token:"
        command_line "gh auth refresh --hostname github.com"
        approve_in_browser auth refresh --hostname github.com \
            || fail "The GitHub CLI didn’t get a new token. Its messages above say why."
    else
        sign_in
    fi
}

# Signed out and in again, for a token that sees every organisation you've signed in to.
sign_in_again() {
    heading "Sign the GitHub CLI in again"
    say "A GitHub CLI token only sees organisations you’d signed in to when it was made."
    say "If an organisation uses single sign-on, sign in to it in your browser first."
    wait_for_return "Press Return when you’re ready."
    if is_signed_in; then
        command_line "gh auth logout --hostname github.com"
        gh auth logout --hostname github.com </dev/tty \
            || fail "The GitHub CLI didn’t sign out. Its messages above say why."
    fi
    sign_in
}

# Copies the token, then keeps an eye on the clipboard for a minute.
copy_token() {
    local token token_hash
    token="$(gh auth token --hostname github.com 2>/dev/null)"
    [ -n "$token" ] || fail "The GitHub CLI has no token. Run this again to sign it in."
    printf '%s' "$token" | pbcopy || fail "Couldn’t copy the token to the clipboard."
    # Only a fingerprint goes to the job below, never the token itself.
    token_hash="$(printf '%s' "$token" | shasum -a 256)"
    token=""

    # Clipboard backstop. PRzzz takes the token off the clipboard once it has signed
    # in with it. If it never does (PRzzz was closed, or signing in failed), this job
    # clears it after a minute, so the token doesn't stay on the clipboard where it
    # could be pasted somewhere by mistake.
    # - `nohup` keeps the job running after this script exits, and after this
    #   Terminal window is closed.
    # - Once a second it checks the clipboard still holds the token. When it doesn't
    #   (PRzzz cleared it, or you copied something else), the job stops at once, so
    #   it only ever clears its own token.
    nohup /bin/bash -c '
        for _ in $(seq "$1"); do
            sleep 1
            [ "$(pbpaste | shasum -a 256)" = "$2" ] || exit 0
        done
        pbcopy </dev/null
    ' przzz-clipboard "$CLIPBOARD_SECONDS" "$token_hash" >/dev/null 2>&1 &
}

open_przzz() {
    if [ -n "$app_path" ]; then
        open "$przzz_app"
    else
        open -b "$BUNDLE_ID"
    fi
}

main() {
    parse_arguments "$@"
    trap on_interrupt INT

    printf '\n%sPRzzz%s %s· sign in with the GitHub CLI%s\n\n' "$bold" "$reset" "$dim" "$reset"
    check_mac
    find_przzz
    check_homebrew
    check_gh

    case "$mode" in
        sso) sign_in_to_organisation ;;
        reset) sign_in_again ;;
        *) is_signed_in || sign_in ;;
    esac

    local login
    login="$(gh api user --jq .login 2>/dev/null)"
    [ -n "$login" ] || fail "The GitHub CLI’s token doesn’t work with GitHub. Run this again with \`reset\` at the end to sign it in again."
    ok "GitHub CLI signed in as @$login"

    wait_for_return "Press Return to copy your GitHub token and return to PRzzz."
    copy_token
    open_przzz
    printf '\n%s✓ Copied. PRzzz is signing you in.%s\n' "$green" "$reset"
    detail "If PRzzz doesn’t use the token, it’s cleared from the clipboard in $CLIPBOARD_SECONDS seconds."
    detail "You can close this window."
}

main "$@"
