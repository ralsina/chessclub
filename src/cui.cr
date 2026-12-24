require "./cui/lib_cui"
require "./cui/app"
require "./cui/frame"
# The pty terminal is POSIX-only (it needs a pseudo-tty): Windows runs
# without it, and msys2 has no libvterm to link anyway.
{% unless flag?(:windows) %}
  require "./cui/vterm"
{% end %}
require "./cui/icons"

module Cui
  VERSION = "0.1.0"
end
