require "./cui/lib_cui"
require "./cui/app"
require "./cui/frame"
# The pty terminal (a child process over a pseudo-tty, drawn as cells)
# only compiles in when asked with -Dterminal: chessclub never uses it,
# and it drags libvterm into the link.
{% if flag?(:terminal) %}
  require "./cui/vterm"
{% end %}
require "./cui/icons"

module Cui
  VERSION = "0.1.0"
end
