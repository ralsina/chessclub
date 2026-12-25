# The program's entry point. src/chessclub.cr only defines the app, so a
# spec can load its classes without a window opening on screen.
require "./chessclub"

Chessclub.run(ARGV)
