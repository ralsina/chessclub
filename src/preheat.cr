require "./trends"
require "./lang"

module Chessclub
  # The pre-heat run: judges the player's latest games with the engine,
  # unattended, so that opening any of them — in a review or in the
  # trends view — later finds its verdicts already in the cache and
  # starts at once. The same cache-first batch the trends view drives;
  # this just drives it from the command line.
  module Preheat
    # Runs the batch to completion, reporting as it goes. Returns the
    # process's exit code: 0 when the games are judged, 1 when they
    # could not be.
    def self.run(summaries : Array(Summary), user : String, engine : String,
                 depth : Int32, output : IO = STDOUT) : Int32
      batch = Trends::Batch.new(summaries, user, engine, depth)
      last_game = 0
      until batch.done?
        batch.poll
        progress = batch.progress
        if progress && progress.game != last_game
          last_game = progress.game
          output.puts Lang.t("judging game %{game} of %{games} — %{cached} already in the cache",
            game: progress.game, games: progress.games, cached: progress.cached)
        end
        sleep 20.milliseconds
      end

      if note = batch.note
        output.puts Lang.t("could not judge the games: %{note}", note: note)
        return 1
      end

      output.puts Lang.t("done: %{judged} judged, %{cached} already in the cache",
        judged: batch.analyzed, cached: batch.from_cache)
      output.puts Lang.t("reviews of these games — and the trends view — now open from the cache.")
      0
    end
  end
end
