#!/usr/bin/zsh -f

# The resident shell acknowledges the request once the picker owns the launch.
socket=$XDG_RUNTIME_DIR/quickshell-application-picker.sock
if [[ -n $XDG_RUNTIME_DIR && -S $socket ]] && zmodload zsh/net/socket && zsocket "$socket" 2>/dev/null; then
  read -r -t 1 -u "$REPLY" result && [[ $result == ok ]]
  exit $?
fi

# Also works with a shell still running the previous configuration.
[[ $(timeout 1 qs -p "$HOME/dotfiles/linux/config/quickshell/shell.qml" ipc call bar openApplications) == ok ]]
