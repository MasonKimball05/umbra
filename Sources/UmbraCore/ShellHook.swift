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
      if [ -n "${ZSH_VERSION-}" ]; then
        _umbra_prompt() {
          builtin local code=$?
          builtin emulate -L zsh
          builtin zle && return
          builtin printf '\033]133;D;%s\007\033]133;A\007' "$code"
        }
        _umbra_runs() { builtin printf '\033]133;C\007'; }
        precmd_functions+=(_umbra_prompt)
        preexec_functions+=(_umbra_runs)
      elif [ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" = 4 ] && [ "${BASH_VERSINFO[1]}" -ge 4 ]; }; then
        _umbra_ends() { builtin local code=$?; builtin printf '\033]133;D;%s\007' "$code"; return "$code"; }
        _umbra_prompt() { builtin local code=$?; builtin printf '\033]133;A\007'; return "$code"; }
        PS0='\e]133;C\a'"${PS0-}"
        case "$(declare -p PROMPT_COMMAND 2>/dev/null)" in
          "declare -a"*) PROMPT_COMMAND=(_umbra_ends "${PROMPT_COMMAND[@]}" _umbra_prompt) ;;
          *) PROMPT_COMMAND=_umbra_ends$'\n'"${PROMPT_COMMAND-}"$'\n'_umbra_prompt ;;
        esac
      fi
    fi
    if [ -n "$_umbra_first" ]; then printf '\033]133;A\007'; fi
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
    static func environment(for shell: String, _ now: [String: String]) -> [String: String] {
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
        return new
    }

    private static func write(_ text: String, _ file: URL) throws {
        if (try? Data(contentsOf: file)) != Data(text.utf8) { try Data(text.utf8).write(to: file, options: .atomic) }
    }

    /// One line to type on another computer. It keeps the script there and has bash and zsh read it.
    static var remote: String {
        let file = "~/.config/umbra/shell.sh"
        return "mkdir -p ~/.config/umbra && echo \(Data(script.utf8).base64EncodedString()) | base64 -d > \(file) && for f in ~/.bashrc ~/.zshrc; do if [ -f $f ]; then grep -q umbra/shell.sh $f || printf '\\n[ -r \(file) ] && . \(file)\\n' >> $f; fi; done; . \(file)"
    }
}
