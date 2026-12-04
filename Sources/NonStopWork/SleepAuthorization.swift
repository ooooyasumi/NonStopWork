import Foundation

/// A local account may invoke exactly the two sleep-setting commands, including
/// after a relaunch. Only the numeric real UID is substituted into shell source.
struct SleepAuthorization {
    let uid: uid_t
    static let directory = "/private/etc/sudoers.d"
    var filename: String { "nonstopwork-\(uid)" }
    var path: String { "\(Self.directory)/\(filename)" }
    var rule: String {
        "#\(uid) ALL=(root) NOPASSWD: NOSETENV: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
    }

    static let authorizationScript = """
        on run argv
            do shell script (item 1 of argv) with administrator privileges with prompt (item 2 of argv)
        end run
        """

    var installScript: String {
        // The temporary name contains a dot, so sudo ignores it. link(2)
        // publishes the validated inode atomically and never overwrites a rule.
        #"""
        set -eu
        export LC_ALL=C
        umask 077
        dir='\#(Self.directory)'
        dest='\#(path)'
        [ -d "$dir" ] && [ ! -L "$dir" ] && [ "$(/usr/bin/stat -f %u "$dir")" = 0 ] || exit 1
        mode=$(/usr/bin/stat -f %OLp "$dir")
        [ "$((0$mode & 022))" -eq 0 ] || exit 1
        /usr/sbin/visudo -c -q
        tmp=$(/usr/bin/mktemp "$dir/.nonstopwork.XXXXXXXX")
        trap '/bin/rm -f "$tmp"' EXIT
        /usr/bin/printf '%s\n' '# Managed by NonStopWork' '\#(rule)' > "$tmp"
        /usr/sbin/chown root:wheel "$tmp"
        /bin/chmod 0440 "$tmp"
        /usr/sbin/visudo -c -q -f "$tmp"
        if ! /bin/link "$tmp" "$dest"; then
            [ -f "$dest" ] && [ ! -L "$dest" ] && /usr/bin/cmp -s "$tmp" "$dest" || exit 1
        fi
        if checked=$(/usr/sbin/visudo -c); then
            case "$checked" in
                *"/sudoers.d/\#(filename): parsed OK"*) exit 0 ;;
            esac
        fi
        if [ "$tmp" -ef "$dest" ]; then /bin/rm -f "$dest"; fi
        exit 1
        """#
    }

    static func isAuthenticationFailure(_ output: String) -> Bool {
        // sudo runs with LC_ALL=C. A pmset or system-configuration failure
        // should surface as such, without starting a new authorization dialog.
        [
            "a password is required", "not in the sudoers file", "is not allowed to execute",
            "may not run sudo"
        ].contains(where: output.contains)
    }
}
