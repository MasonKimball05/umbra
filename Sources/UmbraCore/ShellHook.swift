import Foundation

/// Has a shell say where each command starts and ends, without touching your own settings files.
enum ShellHook {
    /// For bash and zsh. What it prints shows nothing in any terminal.
    static let script = #"""
    # Umbra: has this shell say where each command starts and ends, and whether it worked.
    case $- in *i*) ;; *) return 0 ;; esac
    _umbra_first=${UMBRA_SHELL-}
    if [ -n "$_umbra_first" ]; then
      unset UMBRA_SHELL
      if [ -n "${BASH_VERSION-}" ]; then
        export -n PROMPT_COMMAND
        PROMPT_COMMAND=("${PROMPT_COMMAND[@]//'. "$UMBRA_SHELL"'/:}")
        [ "${#PROMPT_COMMAND[@]}" = 1 ] && PROMPT_COMMAND=${PROMPT_COMMAND[0]}
      fi
    fi
    if [ -z "${_umbra_on-}" ]; then
      _umbra_on=1
      # Printed text can't know this, so it can't pass for what you typed.
      _umbra_key=${UMBRA_KEY:-$RANDOM$RANDOM$RANDOM$RANDOM}
      unset UMBRA_KEY
      _umbra_text() {
        _umbra_said=$1
        case $1 in *[[:cntrl:]]*) _umbra_said= ;; esac
        [ "${#1}" -gt 1000 ] && _umbra_said=
        _umbra_said=${_umbra_said//\%/%25}
        _umbra_said=${_umbra_said//;/%3B}
      }
      # The folder, and its Git branch.
      _umbra_where() {
        builtin local d=$PWD g h=
        while [ -n "$d" ] && [ ! -e "$d/.git" ]; do d=${d%/*}; done
        g=$d/.git
        if [ -n "$d" ] && [ -f "$g" ]; then
          read -r h <"$g"
          g=${h#gitdir: }
          case $g in /*) ;; *) g=$d/$g ;; esac
          h=
        fi
        [ -n "$d" ] && [ -f "$g/HEAD" ] && read -r h <"$g/HEAD"
        case $h in ref:*) h=${h#ref: refs/heads/} ;; *) h=${h:0:7} ;; esac
        _umbra_text "$h"
        h=$_umbra_said
        _umbra_text "$PWD"
        builtin printf '\033]133;A;umbra=%s;dir=%s;branch=%s\007' "$_umbra_key" "$_umbra_said" "$h"
      }
      if [ -n "${ZSH_VERSION-}" ]; then
        _umbra_prompt() {
          builtin local code=$?
          builtin emulate -L zsh
          builtin zle && return
          builtin printf '\033]133;D;%s\007' "$code"
          _umbra_where 2>/dev/null
        }
        _umbra_runs() {
          builtin emulate -L zsh
          _umbra_text "$1"
          builtin printf '\033]133;C;umbra=%s;cmd=%s\007' "$_umbra_key" "$_umbra_said"
        }
        precmd_functions+=(_umbra_prompt)
        preexec_functions+=(_umbra_runs)
      elif [ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" = 4 ] && [ "${BASH_VERSINFO[1]}" -ge 4 ]; }; then
        # The latest in the history, or nothing if it's still the one from before.
        _umbra_typed() {
          builtin local l n
          l=$(HISTTIMEFORMAT= builtin history 1)
          l=${l#"${l%%[0-9]*}"}
          n=${l%%[!0-9]*}
          _umbra_said=
          [ "$n" = "${_umbra_was-}" ] || _umbra_text "${l#"$n"??}"
          [ "$1" = n ] && _umbra_said=$n
          builtin printf %s "$_umbra_said"
        }
        _umbra_ends() { builtin local code=$?; builtin printf '\033]133;D;%s\007' "$code"; return "$code"; }
        _umbra_prompt() { builtin local code=$?; _umbra_was=$(_umbra_typed n); _umbra_where 2>/dev/null; return "$code"; }
        PS0='\e]133;C;umbra=$_umbra_key;cmd=$(_umbra_typed c)\a'"${PS0-}"
        case "$(declare -p PROMPT_COMMAND 2>/dev/null)" in
          "declare -a"*) PROMPT_COMMAND=(_umbra_ends "${PROMPT_COMMAND[@]}" _umbra_prompt) ;;
          *) PROMPT_COMMAND=_umbra_ends$'\n'"${PROMPT_COMMAND-}"$'\n'_umbra_prompt ;;
        esac
        _umbra_was=$(_umbra_typed n)
      fi
    fi
    if [ -n "$_umbra_first" ]; then _umbra_where 2>/dev/null; fi
    unset _umbra_first

    """#

    /// zsh reads this first, in place of your own, which it then reads itself.
    private static let zshenv = #"""
    # Umbra's way in. Your own files are read as always.
    if [[ -n "${UMBRA_ZDOTDIR+x}" ]]; then
      builtin export ZDOTDIR="$UMBRA_ZDOTDIR"
      builtin unset UMBRA_ZDOTDIR
    else
      builtin unset ZDOTDIR
    fi
    if [[ -o interactive ]]; then
      # At the first prompt, once everything of yours has been set up.
      _umbra_start() {
        builtin emulate -L zsh
        precmd_functions=(${precmd_functions:#_umbra_start})
        builtin unfunction _umbra_start
        [[ -r "$UMBRA_SHELL" ]] && builtin source "$UMBRA_SHELL"
      }
      builtin typeset -ga precmd_functions
      precmd_functions+=(_umbra_start)
    fi
    if [[ -r "${ZDOTDIR-$HOME}/.zshenv" ]]; then builtin source "${ZDOTDIR-$HOME}/.zshenv"; fi

    """#

    /// What to add to a new shell's surroundings. Without the files, or for another kind of shell, it starts as it would have.
    static func environment(for shell: String, _ now: [String: String], key: String) -> [String: String] {
        var new = now
        let script = Folder.data.appendingPathComponent("shell.sh"), zsh = Folder.data.appendingPathComponent("zsh")
        do {
            try Folder.prepare()
            switch Path.name(shell) {
            case "zsh":
                try FileManager.default.createDirectory(at: zsh, withIntermediateDirectories: true)
                try write(zshenv, zsh.appendingPathComponent(".zshenv"))
                new["UMBRA_ZDOTDIR"] = now["ZDOTDIR"]
                new["ZDOTDIR"] = zsh.path
            case "bash":
                new["PROMPT_COMMAND"] = #". "$UMBRA_SHELL""# + (now["PROMPT_COMMAND"].map { "\n" + $0 } ?? "")
            default: return now
            }
            try write(Self.script, script)
        } catch { return now }
        new["UMBRA_SHELL"] = script.path
        new["UMBRA_KEY"] = key
        return new
    }

    private static func write(_ text: String, _ file: URL) throws {
        if (try? Data(contentsOf: file)) != Data(text.utf8) { try Data(text.utf8).write(to: file, options: .atomic) }
    }

    /// One line to type on another computer. It keeps the script there and has bash and zsh read it.
    static var remote: String {
        let file = "~/.config/umbra/shell.sh"
        // Without its comments and indents, as there's only so much a line can hold.
        let short = script.split(separator: "\n").map { $0.drop { $0 == " " } }.filter { !$0.isEmpty && !$0.hasPrefix("#") }.joined(separator: "\n") + "\n"
        return "mkdir -p ~/.config/umbra && echo \(Data(short.utf8).base64EncodedString()) | base64 -d > \(file) && for f in ~/.bashrc ~/.zshrc; do if [ -f $f ]; then grep -q umbra/shell.sh $f || printf '\\n[ -r \(file) ] && . \(file)\\n' >> $f; fi; done; . \(file)"
    }
}
