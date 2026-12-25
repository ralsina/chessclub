module Chessclub
  # The interface language. The keys are the English strings the code
  # writes; each language holds its own words for them, and anything a
  # language does not translate shows as the key — English. Names of
  # things the sites send (players, openings, time controls they name
  # themselves) are data and come through as they arrived.
  module Lang
    # The languages the interface speaks, by their codes, named as they
    # name themselves.
    NAMES = {"en" => "English", "es" => "Español"}

    @@current : String = "en"

    # The active language's code; unknown names fall back to English.
    def self.code=(name : String?) : Nil
      @@current = name && NAMES.has_key?(name) ? name : "en"
    end

    def self.code : String
      @@current
    end

    ES = {
      # Picker
      "Latest games"                                 => "Últimas partidas",
      "Settings"                                     => "Ajustes",
      "Import…"                                      => "Importar…",
      "Import a game"                                => "Importar una partida",
      "Paste the PGN of a game, headers and all"     => "Pega el PGN de una partida, cabeceras incluidas",
      "Import"                                       => "Importar",
      "Try again"                                    => "Reintentar",
      "Could not fetch the games"                    => "No se pudo traer las partidas",
      "Fetching @%{user}'s latest games on %{site}…" => "Buscando las últimas partidas de @%{user} en %{site}…",
      "No games in the last two months."             => "Sin partidas en los últimos dos meses.",
      "as White"                                     => "con blancas",
      "as Black"                                     => "con negras",
      "win"                                          => "ganó",
      "loss"                                         => "perdió",
      "draw"                                         => "tablas",
      "bullet"                                       => "balas",
      "rapid"                                        => "rápidas",
      "classical"                                    => "clásicas",
      "daily"                                        => "diarias",

      # Settings
      "Games"                             => "Partidas",
      "Coach"                             => "Entrenador",
      "Engine & pieces"                   => "Motor y piezas",
      "username"                          => "usuario",
      "site"                              => "sitio",
      "provider"                          => "proveedor",
      "model"                             => "modelo",
      "api key"                           => "clave API",
      "depth"                             => "profundidad",
      "pieces"                            => "piezas",
      "language"                          => "idioma",
      "Save"                              => "Guardar",
      "saved ✓"                           => "guardado ✓",
      "back to the games without saving:" => "volver a las partidas sin guardar:",
      "back"                              => "volver",

      # The review
      "move %{n} of %{m}"                                                                                         => "jugada %{n} de %{m}",
      "playing"                                                                                                   => "en juego",
      "White %{a}%"                                                                                               => "Blancas %{a}%",
      "Black %{a}%"                                                                                               => "Negras %{a}%",
      "White"                                                                                                     => "Blancas",
      "Black"                                                                                                     => "Negras",
      "what if"                                                                                                   => "¿y si?",
      "back to the game"                                                                                          => "volver a la partida",
      "from the start position"                                                                                   => "desde la posición inicial",
      "from move %{n}"                                                                                            => "desde la jugada %{n}",
      "from move %{n} — instead of %{move}"                                                                       => "desde la jugada %{n} — en vez de %{move}",
      "step with"                                                                                                 => "navega con",
      "engine off"                                                                                                => "motor apagado",
      "Stockfish · depth %{n}"                                                                                    => "Stockfish · profundidad %{n}",
      "The engine is off"                                                                                         => "El motor está apagado",
      "It sees the board, the engine's verdicts and its lines — ask why a move was bad, or what to play instead." => "Ve el tablero, los veredictos del motor y sus líneas: pregúntale por qué una jugada fue mala, o qué jugar en su lugar.",
      "the engine is thinking…"                                                                                   => "el motor está pensando…",
      "judging move %{n} of %{m}"                                                                                 => "evaluando jugada %{n} de %{m}",
      "Judging the moves with Stockfish — %{done} of %{total}…"                                                   => "Evaluando las jugadas con Stockfish — %{done} de %{total}…",
      "The coach is reading the game…"                                                                            => "El entrenador está leyendo la partida…",
      "thinking…"                                                                                                 => "pensando…",
      "reading the game…"                                                                                         => "leyendo la partida…",

      # The coach's panel
      "The coach is off."                                                                                                                                                        => "El entrenador está apagado.",
      "no endpoint configured"                                                                                                                                                   => "sin endpoint configurado",
      "%{note}: set --llm-base-url and --llm-model, or --llm-provider jimmy for the free chatjimmy.ai coach (see --help), in ~/.config/chessclub/config.yml or the environment." => "%{note}: configura --llm-base-url y --llm-model, o --llm-provider jimmy para el entrenador gratuito de chatjimmy.ai (ver --help), en ~/.config/chessclub/config.yml o el entorno.",
      "Let's go through this game together — step through the moves, or ask me anything."                                                                                        => "Repasemos esta partida juntos: recorre las jugadas o pregúntame lo que quieras.",
      "Ask the coach about this position."                                                                                                                                       => "Pregúntale al entrenador sobre esta posición.",
      "Ask about this move…"                                                                                                                                                     => "Pregunta sobre esta jugada…",

      # How a game ended
      "White wins"                                => "Ganan las blancas",
      "Black wins"                                => "Ganan las negras",
      "Draw"                                      => "Tablas",
      "Draw by stalemate"                         => "Tablas por ahogado",
      "Draw by repetition or the fifty-move rule" => "Tablas por repetición o la regla de las cincuenta jugadas",
      "White wins by checkmate"                   => "Ganan las blancas por jaque mate",
      "Black wins by checkmate"                   => "Ganan las negras por jaque mate",
    }

    # The translated text for a piece of interface, with optional
    # %{name} substitutions.
    def self.t(key : String, **subs) : String
      text = @@current == "es" ? ES.fetch(key, key) : key
      subs.each do |name, value|
        text = text.gsub("%{#{name}}", value.to_s)
      end
      text
    end

    # What the coach is told about the language, appended to its
    # instructions: an empty string means its English is fine.
    def self.coach_instruction : String
      @@current == "es" ? "The player speaks Spanish. Write all of your replies in Spanish." : ""
    end

    # The endings the sites word themselves — chess.com writes whole
    # sentences like "ralsina won on time" — in the interface's
    # language. The vocabulary is small; anything outside it shows as it
    # came.
    def self.outcome(text : String) : String
      return t(text) if ES.has_key?(text)
      return text unless @@current == "es"

      text.gsub(" won on time", " ganó por tiempo")
        .gsub(" won by checkmate", " ganó por jaque mate")
        .gsub(" won by resignation", " ganó por abandono")
        .gsub(" resigned", " abandonó")
        .gsub(" abandoned", " dejó la partida")
        .gsub(" agreed to a draw", " acordó tablas")
        .gsub(" disconnected", " se desconectó")
        .gsub(" checkmated ", " dio jaque mate a ")
        .gsub("Game aborted", "Partida interrumpida")
        .gsub("Time forfeit", "Tiempo agotado")
    end
  end
end
