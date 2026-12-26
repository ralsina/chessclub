module Chessclub
  # The interface language. The keys are the English strings the code
  # writes; each language holds its own words for them, and anything a
  # language does not translate shows as the key — English. Names of
  # things the sites send (players, openings, time controls they name
  # themselves) are data and come through as they arrived.
  #
  # Adding a language is one dictionary here: name it in NAMES, write
  # its Hash covering the same keys as ES, give it a spot in
  # DICTIONARIES and ENDINGS, and the settings menu, the --lang flag
  # and the spec that checks completeness take it from there.
  module Lang
    # The languages the interface speaks, by their codes, named as they
    # name themselves.
    NAMES = {"en" => "English", "es" => "Español", "pt" => "Português",
             "fr" => "Français", "de" => "Deutsch"}

    # What the coach's instructions call each language (NAMES holds the
    # endonyms; the prompt is written in English).
    COACH_NAMES = {"es" => "Spanish", "pt" => "Portuguese",
                   "fr" => "French", "de" => "German"}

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
      "Latest games"                                                                                                   => "Últimas partidas",
      "Settings"                                                                                                       => "Ajustes",
      "Import…"                                                                                                        => "Importar…",
      "Import a game"                                                                                                  => "Importar una partida",
      "Paste the PGN of a game, headers and all"                                                                       => "Pega el PGN de una partida, cabeceras incluidas",
      "Import"                                                                                                         => "Importar",
      "Try again"                                                                                                      => "Reintentar",
      "Could not fetch the games"                                                                                      => "No se pudo traer las partidas",
      "Fetching @%{user}'s latest games on %{site}…"                                                                   => "Buscando las últimas partidas de @%{user} en %{site}…",
      "Welcome to Chessclub"                                                                                           => "Bienvenido a Chessclub",
      "Who are you on chess.com or lichess? Name yourself, tune the rest, and Save — your games list opens."           => "¿Quién eres en chess.com o lichess? Pon tu nombre, ajusta el resto y guarda: se abre tu lista de partidas.",
      "No username yet."                                                                                               => "Todavía no hay nombre de usuario.",
      "judging game %{game} of %{games} — %{cached} already in the cache"                                              => "juzgando partida %{game} de %{games} — %{cached} ya en la caché",
      "could not judge the games: %{note}"                                                                             => "no se pudieron juzgar las partidas: %{note}",
      "done: %{judged} judged, %{cached} already in the cache"                                                         => "listo: %{judged} juzgadas, %{cached} ya en la caché",
      "reviews of these games — and the trends view — now open from the cache."                                        => "las reseñas de estas partidas — y la vista de tendencias — ahora abren desde la caché.",
      "no user to preheat: give --user=<name>, or set user in the config"                                              => "no hay usuario para precalentar: pasa --user=<nombre> o pon user en la configuración",
      "Judging your %{n} games first — this can take a few minutes. The coach reads the numbers when they are all in." => "%{games} partidas por juzgar primero — puede tardar unos minutos. El entrenador lee los números cuando estén todos.",
      "Open settings"                                                                                                  => "Abrir ajustes",
      "No games in the last two months."                                                                               => "Sin partidas en los últimos dos meses.",
      "as White"                                                                                                       => "con blancas",
      "as Black"                                                                                                       => "con negras",
      "win"                                                                                                            => "ganó",
      "loss"                                                                                                           => "perdió",
      "draw"                                                                                                           => "tablas",
      "bullet"                                                                                                         => "balas",
      "rapid"                                                                                                          => "rápidas",
      "classical"                                                                                                      => "clásicas",
      "daily"                                                                                                          => "diarias",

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
      "background warm-up"                => "calentamiento en segundo plano",
      "on"                                => "sí",
      "off"                               => "no",
      "saved ✓"                           => "guardado ✓",
      "back to the games without saving:" => "volver a las partidas sin guardar:",
      "Copy the coach's text"             => "Copiar el texto del entrenador",
      "Close"                             => "Cerrar",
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
      "%{engine} · depth %{n}"                                                                                    => "%{engine} · profundidad %{n}",
      "The engine is off"                                                                                         => "El motor está apagado",
      "It sees the board, the engine's verdicts and its lines — ask why a move was bad, or what to play instead." => "Ve el tablero, los veredictos del motor y sus líneas: pregúntale por qué una jugada fue mala, o qué jugar en su lugar.",
      "the engine is thinking…"                                                                                   => "el motor está pensando…",
      "judging move %{n} of %{m}"                                                                                 => "evaluando jugada %{n} de %{m}",
      "Judging the moves with %{engine} — %{done} of %{total}…"                                                   => "Evaluando las jugadas con %{engine} — %{done} de %{total}…",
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
      "The engine says %{score}"                                                                                                                                                 => "El motor dice %{score}",
      " — the game's move was %{move}"                                                                                                                                           => " — la jugada de la partida fue %{move}",
      ", its best now is %{move}"                                                                                                                                                => ", su mejor jugada ahora es %{move}",

      # How a game ended
      "White wins"                                => "Ganan las blancas",
      "Black wins"                                => "Ganan las negras",
      "Draw"                                      => "Tablas",
      "Draw by stalemate"                         => "Tablas por ahogado",
      "Draw by repetition or the fifty-move rule" => "Tablas por repetición o la regla de las cincuenta jugadas",
      "White wins by checkmate"                   => "Ganan las blancas por jaque mate",
      "Black wins by checkmate"                   => "Ganan las negras por jaque mate",

      # Trends
      "Trends"                                                                                          => "Tendencias",
      "Back to the games"                                                                               => "Volver a las partidas",
      "last %{n} games"                                                                                 => "últimas %{n} partidas",
      "All classes"                                                                                     => "Todas las clases",
      "Judging game %{game} of %{games} — move %{ply} of %{plies} (%{cached} already in the cache)"     => "Juzgando la partida %{game} de %{games} — jugada %{ply} de %{plies} (%{cached} ya en la caché)",
      "Reading the games…"                                                                              => "Leyendo las partidas…",
      "Cancel"                                                                                          => "Cancelar",
      "No trends to show"                                                                               => "No hay tendencias que mostrar",
      "W / D / L"                                                                                       => "G / T / P",
      "accuracy"                                                                                        => "precisión",
      "%{n} games"                                                                                      => "%{n} partidas",
      "Opening"                                                                                         => "Apertura",
      "Middlegame"                                                                                      => "Medio juego",
      "Endgame"                                                                                         => "Final",
      "%{n} moves"                                                                                      => "%{n} jugadas",
      "%{blunders} blunders · %{mistakes} mistakes"                                                     => "%{blunders} errores graves · %{mistakes} mistakes",
      "Time pressure"                                                                                   => "Presión de tiempo",
      "%{errors} errors in %{moves} moves in time trouble (%{rate})"                                    => "%{errors} errores en %{moves} jugadas apurado de tiempo (%{rate})",
      "%{errors} in %{moves} with time to spare (%{rate})"                                              => "%{errors} en %{moves} con tiempo de sobra (%{rate})",
      "Never castled in %{n} of %{total} losses (games longer than 12 moves)."                          => "Nunca enrocó en %{n} de %{total} derrotas (partidas de más de 12 jugadas).",
      "Openings"                                                                                        => "Aperturas",
      "%{n} blunders"                                                                                   => "%{n} errores graves",
      "Worst moments"                                                                                   => "Peores momentos",
      "vs %{opponent} (%{side})"                                                                        => "contra %{opponent} (%{side})",
      "move %{n}: %{san}"                                                                               => "jugada %{n}: %{san}",
      "Ask the coach about these games."                                                                => "Pregúntale al entrenador por estas partidas.",
      "It has the numbers of your last games — ask why an opening scores badly, or what to drill next." => "Tiene los números de tus últimas partidas: pregunta por qué sale mal una apertura, o qué entrenar ahora.",
      "Ask about your games…"                                                                           => "Pregunta por tus partidas…",
      "The coach sees your last %{n} games"                                                             => "El entrenador ve tus últimas %{n} partidas",
      "No engine found: install stockfish, or set CHESSCLUB_STOCKFISH to where it is."                  => "No se encontró un motor: instala stockfish, o define CHESSCLUB_STOCKFISH con su ruta.",
      "%{n} of %{total} games could not be judged."                                                     => "No se pudo juzgar %{n} de %{total} partidas.",
      "Unlabelled"                                                                                      => "Sin nombre",
      "Turn the coach on to get its reading of these games."                                            => "Activa el entrenador para tener su lectura de estas partidas.",
      "%{games} games · %{w}W %{d}D %{l}L · %{blunders} blunders"                                       => "%{games} partidas · %{w}G %{d}T %{l}P · %{blunders} meteduras de pata",
    }

    PT = {
      # Picker
      "Latest games"                                                                                                   => "Últimas partidas",
      "Settings"                                                                                                       => "Configurações",
      "Import…"                                                                                                        => "Importar…",
      "Import a game"                                                                                                  => "Importar uma partida",
      "Paste the PGN of a game, headers and all"                                                                       => "Cole o PGN de uma partida, com os cabeçalhos",
      "Import"                                                                                                         => "Importar",
      "Try again"                                                                                                      => "Tentar de novo",
      "Could not fetch the games"                                                                                      => "Não foi possível buscar as partidas",
      "Fetching @%{user}'s latest games on %{site}…"                                                                   => "Buscando as últimas partidas de @%{user} em %{site}…",
      "Welcome to Chessclub"                                                                                           => "Bem-vindo ao Chessclub",
      "Who are you on chess.com or lichess? Name yourself, tune the rest, and Save — your games list opens."           => "Quem é você no chess.com ou lichess? Diga seu nome, ajuste o resto e salve: sua lista de partidas abre.",
      "No username yet."                                                                                               => "Ainda sem nome de usuário.",
      "judging game %{game} of %{games} — %{cached} already in the cache"                                              => "julgando partida %{game} de %{games} — %{cached} já no cache",
      "could not judge the games: %{note}"                                                                             => "não foi possível julgar as partidas: %{note}",
      "done: %{judged} judged, %{cached} already in the cache"                                                         => "pronto: %{judged} julgadas, %{cached} já no cache",
      "reviews of these games — and the trends view — now open from the cache."                                        => "as análises destas partidas — e a visão de tendências — agora abrem do cache.",
      "no user to preheat: give --user=<name>, or set user in the config"                                              => "sem usuário para pré-aquecer: passe --user=<nome> ou defina user na configuração",
      "Judging your %{n} games first — this can take a few minutes. The coach reads the numbers when they are all in." => "%{games} partidas a julgar primeiro — pode demorar alguns minutos. O treinador lê os números quando estiverem todos.",
      "Open settings"                                                                                                  => "Abrir ajustes",
      "No games in the last two months."                                                                               => "Sem partidas nos últimos dois meses.",
      "as White"                                                                                                       => "de brancas",
      "as Black"                                                                                                       => "de pretas",
      "win"                                                                                                            => "vitória",
      "loss"                                                                                                           => "derrota",
      "draw"                                                                                                           => "empate",
      "bullet"                                                                                                         => "bala",
      "rapid"                                                                                                          => "rápidas",
      "classical"                                                                                                      => "clássicas",
      "daily"                                                                                                          => "diárias",

      # Settings
      "Games"                             => "Partidas",
      "Coach"                             => "Treinador",
      "Engine & pieces"                   => "Motor e peças",
      "username"                          => "usuário",
      "site"                              => "site",
      "provider"                          => "provedor",
      "model"                             => "modelo",
      "api key"                           => "chave API",
      "depth"                             => "profundidade",
      "pieces"                            => "peças",
      "language"                          => "idioma",
      "Save"                              => "Salvar",
      "background warm-up"                => "aquecimento em segundo plano",
      "on"                                => "sim",
      "off"                               => "não",
      "saved ✓"                           => "salvo ✓",
      "back to the games without saving:" => "voltar às partidas sem salvar:",
      "Copy the coach's text"             => "Copiar o texto do treinador",
      "Close"                             => "Fechar",
      "back"                              => "voltar",

      # The review
      "move %{n} of %{m}"                                                                                         => "jogada %{n} de %{m}",
      "playing"                                                                                                   => "em jogo",
      "White %{a}%"                                                                                               => "Brancas %{a}%",
      "Black %{a}%"                                                                                               => "Pretas %{a}%",
      "White"                                                                                                     => "Brancas",
      "Black"                                                                                                     => "Pretas",
      "what if"                                                                                                   => "e se?",
      "back to the game"                                                                                          => "voltar à partida",
      "from the start position"                                                                                   => "desde a posição inicial",
      "from move %{n}"                                                                                            => "desde a jogada %{n}",
      "from move %{n} — instead of %{move}"                                                                       => "desde a jogada %{n} — em vez de %{move}",
      "step with"                                                                                                 => "navegue com",
      "engine off"                                                                                                => "motor desligado",
      "%{engine} · depth %{n}"                                                                                    => "%{engine} · profundidade %{n}",
      "The engine is off"                                                                                         => "O motor está desligado",
      "It sees the board, the engine's verdicts and its lines — ask why a move was bad, or what to play instead." => "Vê o tabuleiro, os veredictos do motor e suas linhas: pergunte por que uma jogada foi ruim, ou o que jogar em seu lugar.",
      "the engine is thinking…"                                                                                   => "o motor está pensando…",
      "judging move %{n} of %{m}"                                                                                 => "avaliando jogada %{n} de %{m}",
      "Judging the moves with %{engine} — %{done} of %{total}…"                                                   => "Avaliando as jogadas com %{engine} — %{done} de %{total}…",
      "The coach is reading the game…"                                                                            => "O treinador está lendo a partida…",
      "thinking…"                                                                                                 => "pensando…",
      "reading the game…"                                                                                         => "lendo a partida…",

      # The coach's panel
      "The coach is off."                                                                                                                                                        => "O treinador está desligado.",
      "no endpoint configured"                                                                                                                                                   => "sem endpoint configurado",
      "%{note}: set --llm-base-url and --llm-model, or --llm-provider jimmy for the free chatjimmy.ai coach (see --help), in ~/.config/chessclub/config.yml or the environment." => "%{note}: configure --llm-base-url e --llm-model, ou --llm-provider jimmy para o treinador gratuito de chatjimmy.ai (ver --help), em ~/.config/chessclub/config.yml ou no ambiente.",
      "Let's go through this game together — step through the moves, or ask me anything."                                                                                        => "Vamos revisar esta partida juntos: percorra as jogadas ou pergunte-me o que quiser.",
      "Ask the coach about this position."                                                                                                                                       => "Pergunte ao treinador sobre esta posição.",
      "Ask about this move…"                                                                                                                                                     => "Pergunte sobre esta jogada…",
      "The engine says %{score}"                                                                                                                                                 => "O motor diz %{score}",
      " — the game's move was %{move}"                                                                                                                                           => " — a jogada da partida foi %{move}",
      ", its best now is %{move}"                                                                                                                                                => ", sua melhor jogada agora é %{move}",

      # How a game ended
      "White wins"                                => "Vitória das brancas",
      "Black wins"                                => "Vitória das pretas",
      "Draw"                                      => "Empate",
      "Draw by stalemate"                         => "Empate por afogamento",
      "Draw by repetition or the fifty-move rule" => "Empate por repetição ou a regra das cinquenta jogadas",
      "White wins by checkmate"                   => "Vitória das brancas por xeque-mate",
      "Black wins by checkmate"                   => "Vitória das pretas por xeque-mate",

      # Trends
      "Trends"                                                                                          => "Tendências",
      "Back to the games"                                                                               => "Voltar às partidas",
      "last %{n} games"                                                                                 => "últimas %{n} partidas",
      "All classes"                                                                                     => "Todas as classes",
      "Judging game %{game} of %{games} — move %{ply} of %{plies} (%{cached} already in the cache)"     => "Avaliando a partida %{game} de %{games} — lance %{ply} de %{plies} (%{cached} já em cache)",
      "Reading the games…"                                                                              => "Lendo as partidas…",
      "Cancel"                                                                                          => "Cancelar",
      "No trends to show"                                                                               => "Não há tendências a mostrar",
      "W / D / L"                                                                                       => "V / E / D",
      "accuracy"                                                                                        => "precisão",
      "%{n} games"                                                                                      => "%{n} partidas",
      "Opening"                                                                                         => "Abertura",
      "Middlegame"                                                                                      => "Meio-jogo",
      "Endgame"                                                                                         => "Final",
      "%{n} moves"                                                                                      => "%{n} lances",
      "%{blunders} blunders · %{mistakes} mistakes"                                                     => "%{blunders} erros graves · %{mistakes} deslizes",
      "Time pressure"                                                                                   => "Pressão de tempo",
      "%{errors} errors in %{moves} moves in time trouble (%{rate})"                                    => "%{errors} erros em %{moves} lances com pouco tempo (%{rate})",
      "%{errors} in %{moves} with time to spare (%{rate})"                                              => "%{errors} em %{moves} com tempo de sobra (%{rate})",
      "Never castled in %{n} of %{total} losses (games longer than 12 moves)."                          => "Nunca fez roque em %{n} de %{total} derrotas (partidas com mais de 12 lances).",
      "Openings"                                                                                        => "Aberturas",
      "%{n} blunders"                                                                                   => "%{n} erros graves",
      "Worst moments"                                                                                   => "Piores momentos",
      "vs %{opponent} (%{side})"                                                                        => "contra %{opponent} (%{side})",
      "move %{n}: %{san}"                                                                               => "lance %{n}: %{san}",
      "Ask the coach about these games."                                                                => "Pergunte ao treinador sobre estas partidas.",
      "It has the numbers of your last games — ask why an opening scores badly, or what to drill next." => "Ele tem os números das suas últimas partidas: pergunte por que uma abertura vai mal, ou o que treinar agora.",
      "Ask about your games…"                                                                           => "Pergunte sobre suas partidas…",
      "The coach sees your last %{n} games"                                                             => "O treinador vê suas últimas %{n} partidas",
      "No engine found: install stockfish, or set CHESSCLUB_STOCKFISH to where it is."                  => "Nenhum motor encontrado: instale o stockfish, ou aponte CHESSCLUB_STOCKFISH para ele.",
      "%{n} of %{total} games could not be judged."                                                     => "Não foi possível avaliar %{n} de %{total} partidas.",
      "Unlabelled"                                                                                      => "Sem nome",
      "Turn the coach on to get its reading of these games."                                            => "Ative o treinador para ter a leitura dele destas partidas.",
      "%{games} games · %{w}W %{d}D %{l}L · %{blunders} blunders"                                       => "%{games} partidas · %{w}V %{d}E %{l}D · %{blunders} erros graves",
    }

    FR = {
      # Picker
      "Latest games"                                                                                                   => "Dernières parties",
      "Settings"                                                                                                       => "Paramètres",
      "Import…"                                                                                                        => "Importer…",
      "Import a game"                                                                                                  => "Importer une partie",
      "Paste the PGN of a game, headers and all"                                                                       => "Collez le PGN d'une partie, en-têtes comprises",
      "Import"                                                                                                         => "Importer",
      "Try again"                                                                                                      => "Réessayer",
      "Could not fetch the games"                                                                                      => "Impossible de récupérer les parties",
      "Fetching @%{user}'s latest games on %{site}…"                                                                   => "Récupération des dernières parties de @%{user} sur %{site}…",
      "Welcome to Chessclub"                                                                                           => "Bienvenue dans Chessclub",
      "Who are you on chess.com or lichess? Name yourself, tune the rest, and Save — your games list opens."           => "Qui êtes-vous sur chess.com ou lichess ? Donnez votre nom, réglez le reste et enregistrez : votre liste de parties s'ouvre.",
      "No username yet."                                                                                               => "Pas encore de nom d'utilisateur.",
      "judging game %{game} of %{games} — %{cached} already in the cache"                                              => "juge la partie %{game} sur %{games} — %{cached} déjà en cache",
      "could not judge the games: %{note}"                                                                             => "impossible de juger les parties : %{note}",
      "done: %{judged} judged, %{cached} already in the cache"                                                         => "fait : %{judged} jugées, %{cached} déjà en cache",
      "reviews of these games — and the trends view — now open from the cache."                                        => "les analyses de ces parties — et la vue des tendances — s'ouvrent maintenant depuis le cache.",
      "no user to preheat: give --user=<name>, or set user in the config"                                              => "pas d'utilisateur à préchauffer : donnez --user=<nom> ou réglez user dans la configuration",
      "Judging your %{n} games first — this can take a few minutes. The coach reads the numbers when they are all in." => "%{games} parties à juger d'abord — cela peut prendre quelques minutes. Le coach lit les chiffres quand ils sont tous là.",
      "Open settings"                                                                                                  => "Ouvrir les réglages",
      "No games in the last two months."                                                                               => "Pas de parties ces deux derniers mois.",
      "as White"                                                                                                       => "avec les blancs",
      "as Black"                                                                                                       => "avec les noirs",
      "win"                                                                                                            => "victoire",
      "loss"                                                                                                           => "défaite",
      "draw"                                                                                                           => "nulle",
      "bullet"                                                                                                         => "bullet",
      "rapid"                                                                                                          => "rapides",
      "classical"                                                                                                      => "classiques",
      "daily"                                                                                                          => "quotidiennes",

      # Settings
      "Games"                             => "Parties",
      "Coach"                             => "Coach",
      "Engine & pieces"                   => "Moteur et pièces",
      "username"                          => "utilisateur",
      "site"                              => "site",
      "provider"                          => "fournisseur",
      "model"                             => "modèle",
      "api key"                           => "clé API",
      "depth"                             => "profondeur",
      "pieces"                            => "pièces",
      "language"                          => "langue",
      "Save"                              => "Enregistrer",
      "background warm-up"                => "préchauffage en arrière-plan",
      "on"                                => "oui",
      "off"                               => "non",
      "saved ✓"                           => "enregistré ✓",
      "back to the games without saving:" => "revenir aux parties sans enregistrer :",
      "Copy the coach's text"             => "Copier le texte du coach",
      "Close"                             => "Fermer",
      "back"                              => "retour",

      # The review
      "move %{n} of %{m}"                                                                                         => "coup %{n} sur %{m}",
      "playing"                                                                                                   => "en cours",
      "White %{a}%"                                                                                               => "Blancs %{a}%",
      "Black %{a}%"                                                                                               => "Noirs %{a}%",
      "White"                                                                                                     => "Blancs",
      "Black"                                                                                                     => "Noirs",
      "what if"                                                                                                   => "et si… ?",
      "back to the game"                                                                                          => "revenir à la partie",
      "from the start position"                                                                                   => "depuis la position initiale",
      "from move %{n}"                                                                                            => "depuis le coup %{n}",
      "from move %{n} — instead of %{move}"                                                                       => "depuis le coup %{n} — au lieu de %{move}",
      "step with"                                                                                                 => "navigue avec",
      "engine off"                                                                                                => "moteur éteint",
      "%{engine} · depth %{n}"                                                                                    => "%{engine} · profondeur %{n}",
      "The engine is off"                                                                                         => "Le moteur est éteint",
      "It sees the board, the engine's verdicts and its lines — ask why a move was bad, or what to play instead." => "Il voit l'échiquier, les verdicts du moteur et ses lignes : demande pourquoi un coup était mauvais, ou quoi jouer à la place.",
      "the engine is thinking…"                                                                                   => "le moteur réfléchit…",
      "judging move %{n} of %{m}"                                                                                 => "évaluation du coup %{n} sur %{m}",
      "Judging the moves with %{engine} — %{done} of %{total}…"                                                   => "Évaluation des coups avec %{engine} — %{done} sur %{total}…",
      "The coach is reading the game…"                                                                            => "Le coach lit la partie…",
      "thinking…"                                                                                                 => "réfléchit…",
      "reading the game…"                                                                                         => "lit la partie…",

      # The coach's panel
      "The coach is off."                                                                                                                                                        => "Le coach est éteint.",
      "no endpoint configured"                                                                                                                                                   => "aucun endpoint configuré",
      "%{note}: set --llm-base-url and --llm-model, or --llm-provider jimmy for the free chatjimmy.ai coach (see --help), in ~/.config/chessclub/config.yml or the environment." => "%{note} : configurez --llm-base-url et --llm-model, ou --llm-provider jimmy pour le coach gratuit de chatjimmy.ai (voir --help), dans ~/.config/chessclub/config.yml ou l'environnement.",
      "Let's go through this game together — step through the moves, or ask me anything."                                                                                        => "Parcourons cette partie ensemble : avance dans les coups ou demande-moi ce que tu veux.",
      "Ask the coach about this position."                                                                                                                                       => "Demande au coach à propos de cette position.",
      "Ask about this move…"                                                                                                                                                     => "Pose une question sur ce coup…",
      "The engine says %{score}"                                                                                                                                                 => "Le moteur dit %{score}",
      " — the game's move was %{move}"                                                                                                                                           => " — le coup de la partie était %{move}",
      ", its best now is %{move}"                                                                                                                                                => ", son meilleur coup est maintenant %{move}",

      # How a game ended
      "White wins"                                => "Victoire des blancs",
      "Black wins"                                => "Victoire des noirs",
      "Draw"                                      => "Nulle",
      "Draw by stalemate"                         => "Nulle par pat",
      "Draw by repetition or the fifty-move rule" => "Nulle par répétition ou règle des cinquante coups",
      "White wins by checkmate"                   => "Victoire des blancs par mat",
      "Black wins by checkmate"                   => "Victoire des noirs par mat",

      # Trends
      "Trends"                                                                                          => "Tendances",
      "Back to the games"                                                                               => "Retour aux parties",
      "last %{n} games"                                                                                 => "les %{n} dernières parties",
      "All classes"                                                                                     => "Toutes les cadences",
      "Judging game %{game} of %{games} — move %{ply} of %{plies} (%{cached} already in the cache)"     => "Analyse de la partie %{game} sur %{games} — coup %{ply} sur %{plies} (%{cached} déjà en cache)",
      "Reading the games…"                                                                              => "Lecture des parties…",
      "Cancel"                                                                                          => "Annuler",
      "No trends to show"                                                                               => "Aucune tendance à montrer",
      "W / D / L"                                                                                       => "G / N / P",
      "accuracy"                                                                                        => "précision",
      "%{n} games"                                                                                      => "%{n} parties",
      "Opening"                                                                                         => "Ouverture",
      "Middlegame"                                                                                      => "Milieu de partie",
      "Endgame"                                                                                         => "Finale",
      "%{n} moves"                                                                                      => "%{n} coups",
      "%{blunders} blunders · %{mistakes} mistakes"                                                     => "%{blunders} gaffes · %{mistakes} fautes",
      "Time pressure"                                                                                   => "Pression du temps",
      "%{errors} errors in %{moves} moves in time trouble (%{rate})"                                    => "%{errors} erreurs en %{moves} coups dans le zeitnot (%{rate})",
      "%{errors} in %{moves} with time to spare (%{rate})"                                              => "%{errors} en %{moves} avec du temps devant soi (%{rate})",
      "Never castled in %{n} of %{total} losses (games longer than 12 moves)."                          => "Jamais roqué dans %{n} de %{total} défaites (parties de plus de 12 coups).",
      "Openings"                                                                                        => "Ouvertures",
      "%{n} blunders"                                                                                   => "%{n} gaffes",
      "Worst moments"                                                                                   => "Pires moments",
      "vs %{opponent} (%{side})"                                                                        => "contre %{opponent} (%{side})",
      "move %{n}: %{san}"                                                                               => "coup %{n} : %{san}",
      "Ask the coach about these games."                                                                => "Demandez au coach à propos de ces parties.",
      "It has the numbers of your last games — ask why an opening scores badly, or what to drill next." => "Il a les chiffres de vos dernières parties : demandez pourquoi une ouverture mal tourne, ou quoi travailler ensuite.",
      "Ask about your games…"                                                                           => "Posez une question sur vos parties…",
      "The coach sees your last %{n} games"                                                             => "Le coach voit vos %{n} dernières parties",
      "No engine found: install stockfish, or set CHESSCLUB_STOCKFISH to where it is."                  => "Aucun moteur trouvé : installez stockfish, ou indiquez son chemin dans CHESSCLUB_STOCKFISH.",
      "%{n} of %{total} games could not be judged."                                                     => "%{n} parties sur %{total} n'ont pas pu être analysées.",
      "Unlabelled"                                                                                      => "Sans nom",
      "Turn the coach on to get its reading of these games."                                            => "Activez le coach pour avoir sa lecture de ces parties.",
      "%{games} games · %{w}W %{d}D %{l}L · %{blunders} blunders"                                       => "%{games} parties · %{w}G %{d}N %{l}P · %{blunders} gaffes",
    }

    DE = {
      # Picker
      "Latest games"                                                                                                   => "Neueste Partien",
      "Settings"                                                                                                       => "Einstellungen",
      "Import…"                                                                                                        => "Importieren…",
      "Import a game"                                                                                                  => "Eine Partie importieren",
      "Paste the PGN of a game, headers and all"                                                                       => "Füge den PGN einer Partie ein, mit Kopfzeilen",
      "Import"                                                                                                         => "Importieren",
      "Try again"                                                                                                      => "Erneut versuchen",
      "Could not fetch the games"                                                                                      => "Partien konnten nicht geladen werden",
      "Fetching @%{user}'s latest games on %{site}…"                                                                   => "Neueste Partien von @%{user} auf %{site} werden geladen…",
      "Welcome to Chessclub"                                                                                           => "Willkommen bei Chessclub",
      "Who are you on chess.com or lichess? Name yourself, tune the rest, and Save — your games list opens."           => "Wer sind Sie auf chess.com oder lichess? Nennen Sie Ihren Namen, stellen Sie den Rest ein und speichern Sie — Ihre Partienliste öffnet sich.",
      "No username yet."                                                                                               => "Noch kein Benutzername.",
      "judging game %{game} of %{games} — %{cached} already in the cache"                                              => "bewerte Partie %{game} von %{games} — %{cached} schon im Cache",
      "could not judge the games: %{note}"                                                                             => "Partien konnten nicht bewertet werden: %{note}",
      "done: %{judged} judged, %{cached} already in the cache"                                                         => "fertig: %{judged} bewertet, %{cached} schon im Cache",
      "reviews of these games — and the trends view — now open from the cache."                                        => "Die Analysen dieser Partien — und die Trends-Ansicht — öffnen jetzt aus dem Cache.",
      "no user to preheat: give --user=<name>, or set user in the config"                                              => "kein Benutzer zum Aufwärmen: --user=<Name> angeben oder user in der Konfiguration setzen",
      "Judging your %{n} games first — this can take a few minutes. The coach reads the numbers when they are all in." => "%{games} Partien zuerst zu bewerten — das kann ein paar Minuten dauern. Der Trainer liest die Zahlen, wenn alle da sind.",
      "Open settings"                                                                                                  => "Einstellungen öffnen",
      "No games in the last two months."                                                                               => "Keine Partien in den letzten zwei Monaten.",
      "as White"                                                                                                       => "mit Weiß",
      "as Black"                                                                                                       => "mit Schwarz",
      "win"                                                                                                            => "Sieg",
      "loss"                                                                                                           => "Niederlage",
      "draw"                                                                                                           => "Remis",
      "bullet"                                                                                                         => "Bullet",
      "rapid"                                                                                                          => "Schnell",
      "classical"                                                                                                      => "Klassisch",
      "daily"                                                                                                          => "Täglich",

      # Settings
      "Games"                             => "Partien",
      "Coach"                             => "Trainer",
      "Engine & pieces"                   => "Engine & Figuren",
      "username"                          => "Benutzer",
      "site"                              => "Seite",
      "provider"                          => "Anbieter",
      "model"                             => "Modell",
      "api key"                           => "API-Schlüssel",
      "depth"                             => "Tiefe",
      "pieces"                            => "Figuren",
      "language"                          => "Sprache",
      "Save"                              => "Speichern",
      "background warm-up"                => "Aufwärmen im Hintergrund",
      "on"                                => "ein",
      "off"                               => "aus",
      "saved ✓"                           => "gespeichert ✓",
      "back to the games without saving:" => "zurück zu den Partien, ohne zu speichern:",
      "Copy the coach's text"             => "Den Trainertext kopieren",
      "Close"                             => "Schließen",
      "back"                              => "Zurück",

      # The review
      "move %{n} of %{m}"                                                                                         => "Zug %{n} von %{m}",
      "playing"                                                                                                   => "läuft",
      "White %{a}%"                                                                                               => "Weiß %{a}%",
      "Black %{a}%"                                                                                               => "Schwarz %{a}%",
      "White"                                                                                                     => "Weiß",
      "Black"                                                                                                     => "Schwarz",
      "what if"                                                                                                   => "Was wenn?",
      "back to the game"                                                                                          => "zurück zur Partie",
      "from the start position"                                                                                   => "ab der Startstellung",
      "from move %{n}"                                                                                            => "ab Zug %{n}",
      "from move %{n} — instead of %{move}"                                                                       => "ab Zug %{n} — statt %{move}",
      "step with"                                                                                                 => "navigiere mit",
      "engine off"                                                                                                => "Engine aus",
      "%{engine} · depth %{n}"                                                                                    => "%{engine} · Tiefe %{n}",
      "The engine is off"                                                                                         => "Die Engine ist aus",
      "It sees the board, the engine's verdicts and its lines — ask why a move was bad, or what to play instead." => "Er sieht das Brett, die Urteile der Engine und ihre Varianten: frag, warum ein Zug schlecht war, oder was du stattdessen spielen kannst.",
      "the engine is thinking…"                                                                                   => "die Engine denkt…",
      "judging move %{n} of %{m}"                                                                                 => "Zug %{n} von %{m} wird bewertet",
      "Judging the moves with %{engine} — %{done} of %{total}…"                                                   => "Züge werden mit %{engine} bewertet — %{done} von %{total}…",
      "The coach is reading the game…"                                                                            => "Der Trainer liest die Partie…",
      "thinking…"                                                                                                 => "denkt…",
      "reading the game…"                                                                                         => "liest die Partie…",

      # The coach's panel
      "The coach is off."                                                                                                                                                        => "Der Trainer ist aus.",
      "no endpoint configured"                                                                                                                                                   => "kein Endpoint konfiguriert",
      "%{note}: set --llm-base-url and --llm-model, or --llm-provider jimmy for the free chatjimmy.ai coach (see --help), in ~/.config/chessclub/config.yml or the environment." => "%{note}: setze --llm-base-url und --llm-model, oder --llm-provider jimmy für den kostenlosen chatjimmy.ai-Trainer (siehe --help), in ~/.config/chessclub/config.yml oder der Umgebung.",
      "Let's go through this game together — step through the moves, or ask me anything."                                                                                        => "Gehen wir diese Partie gemeinsam durch: blättere durch die Züge oder frag mich alles.",
      "Ask the coach about this position."                                                                                                                                       => "Frag den Trainer zu dieser Stellung.",
      "Ask about this move…"                                                                                                                                                     => "Frag zu diesem Zug…",
      "The engine says %{score}"                                                                                                                                                 => "Die Engine sagt %{score}",
      " — the game's move was %{move}"                                                                                                                                           => " — der Zug der Partie war %{move}",
      ", its best now is %{move}"                                                                                                                                                => ", ihr bester Zug ist jetzt %{move}",

      # How a game ended
      "White wins"                                => "Weiß gewinnt",
      "Black wins"                                => "Schwarz gewinnt",
      "Draw"                                      => "Remis",
      "Draw by stalemate"                         => "Remis durch Patt",
      "Draw by repetition or the fifty-move rule" => "Remis durch Wiederholung oder die 50-Züge-Regel",
      "White wins by checkmate"                   => "Weiß gewinnt durch Schachmatt",
      "Black wins by checkmate"                   => "Schwarz gewinnt durch Schachmatt",

      # Trends
      "Trends"                                                                                          => "Trends",
      "Back to the games"                                                                               => "Zurück zu den Partien",
      "last %{n} games"                                                                                 => "die letzten %{n} Partien",
      "All classes"                                                                                     => "Alle Bedenkzeiten",
      "Judging game %{game} of %{games} — move %{ply} of %{plies} (%{cached} already in the cache)"     => "Partie %{game} von %{games} wird bewertet — Zug %{ply} von %{plies} (%{cached} schon im Cache)",
      "Reading the games…"                                                                              => "Die Partien werden gelesen…",
      "Cancel"                                                                                          => "Abbrechen",
      "No trends to show"                                                                               => "Keine Trends zu zeigen",
      "W / D / L"                                                                                       => "S / R / N",
      "accuracy"                                                                                        => "Genauigkeit",
      "%{n} games"                                                                                      => "%{n} Partien",
      "Opening"                                                                                         => "Eröffnung",
      "Middlegame"                                                                                      => "Mittelspiel",
      "Endgame"                                                                                         => "Endspiel",
      "%{n} moves"                                                                                      => "%{n} Züge",
      "%{blunders} blunders · %{mistakes} mistakes"                                                     => "%{blunders} Patzer · %{mistakes} Fehler",
      "Time pressure"                                                                                   => "Zeitnot",
      "%{errors} errors in %{moves} moves in time trouble (%{rate})"                                    => "%{errors} Fehler in %{moves} Zügen in Zeitnot (%{rate})",
      "%{errors} in %{moves} with time to spare (%{rate})"                                              => "%{errors} in %{moves} mit Zeit im Rücken (%{rate})",
      "Never castled in %{n} of %{total} losses (games longer than 12 moves)."                          => "In %{n} von %{total} Niederlagen nie rochiert (Partien länger als 12 Züge).",
      "Openings"                                                                                        => "Eröffnungen",
      "%{n} blunders"                                                                                   => "%{n} Patzer",
      "Worst moments"                                                                                   => "Schlimmste Momente",
      "vs %{opponent} (%{side})"                                                                        => "gegen %{opponent} (%{side})",
      "move %{n}: %{san}"                                                                               => "Zug %{n}: %{san}",
      "Ask the coach about these games."                                                                => "Frag den Trainer zu diesen Partien.",
      "It has the numbers of your last games — ask why an opening scores badly, or what to drill next." => "Er kennt die Zahlen deiner letzten Partien — frag, warum eine Eröffnung schlecht läuft, oder was du als Nächstes üben solltest.",
      "Ask about your games…"                                                                           => "Frage zu deinen Partien…",
      "The coach sees your last %{n} games"                                                             => "Der Trainer sieht deine letzten %{n} Partien",
      "No engine found: install stockfish, or set CHESSCLUB_STOCKFISH to where it is."                  => "Keine Engine gefunden: installiere stockfish oder setze CHESSCLUB_STOCKFISH auf seinen Pfad.",
      "%{n} of %{total} games could not be judged."                                                     => "%{n} von %{total} Partien konnten nicht bewertet werden.",
      "Unlabelled"                                                                                      => "Ohne Name",
      "Turn the coach on to get its reading of these games."                                            => "Schalte den Trainer ein, um seine Lesart dieser Partien zu bekommen.",
      "%{games} games · %{w}W %{d}D %{l}L · %{blunders} blunders"                                       => "%{games} Partien · %{w}S %{d}R %{l}N · %{blunders} Patzer",
    }

    DICTIONARIES = {"es" => ES, "pt" => PT, "fr" => FR, "de" => DE}

    # The endings the sites word themselves — chess.com writes whole
    # sentences like "ralsina won on time" — one vocabulary per
    # language, each an ordered list of (phrase, translation).
    ENDINGS = {
      "es" => [
        {" won on time", " ganó por tiempo"},
        {" won by checkmate", " ganó por jaque mate"},
        {" won by resignation", " ganó por abandono"},
        {" resigned", " abandonó"},
        {" abandoned", " dejó la partida"},
        {" agreed to a draw", " acordó tablas"},
        {" disconnected", " se desconectó"},
        {" checkmated ", " dio jaque mate a "},
        {"Game aborted", "Partida interrumpida"},
        {"Time forfeit", "Tiempo agotado"},
      ],
      "pt" => [
        {" won on time", " venceu no tempo"},
        {" won by checkmate", " venceu por xeque-mate"},
        {" won by resignation", " venceu por desistência"},
        {" resigned", " desistiu"},
        {" abandoned", " deixou a partida"},
        {" agreed to a draw", " concordou com o empate"},
        {" disconnected", " desconectou-se"},
        {" checkmated ", " deu xeque-mate em "},
        {"Game aborted", "Partida interrompida"},
        {"Time forfeit", "Tempo esgotado"},
      ],
      "fr" => [
        {" won on time", " a gagné au temps"},
        {" won by checkmate", " a gagné par mat"},
        {" won by resignation", " a gagné par abandon"},
        {" resigned", " a abandonné"},
        {" abandoned", " a quitté la partie"},
        {" agreed to a draw", " a accepté la nulle"},
        {" disconnected", " s'est déconnecté"},
        {" checkmated ", " a maté "},
        {"Game aborted", "Partie interrompue"},
        {"Time forfeit", "Temps écoulé"},
      ],
      "de" => [
        {" won on time", " gewann auf Zeit"},
        {" won by checkmate", " gewann durch Schachmatt"},
        {" won by resignation", " gewann durch Aufgabe"},
        {" resigned", " gab auf"},
        {" abandoned", " verließ die Partie"},
        {" agreed to a draw", " einigte sich auf Remis"},
        {" disconnected", " trennte die Verbindung"},
        {" checkmated ", " setzte Schachmatt "},
        {"Game aborted", "Partie abgebrochen"},
        {"Time forfeit", "Zeit überschritten"},
      ],
    }

    # The translated text for a piece of interface, with optional
    # %{name} substitutions.
    def self.t(key : String, **subs) : String
      text = DICTIONARIES[@@current]?.try(&.fetch(key, key)) || key
      subs.each do |name, value|
        text = text.gsub("%{#{name}}", value.to_s)
      end
      text
    end

    # What the coach is told about the language, appended to its
    # instructions: an empty string means its English is fine.
    def self.coach_instruction : String
      name = COACH_NAMES[@@current]? || return ""

      "The player speaks #{name}. Write all of your replies in #{name}."
    end

    # The endings the sites word themselves, in the interface's
    # language. The vocabulary is small; anything outside it shows as
    # it came.
    def self.outcome(text : String) : String
      return t(text) if DICTIONARIES[@@current]?.try(&.has_key?(text))

      ENDINGS[@@current]?.try do |vocabulary|
        vocabulary.each do |phrase, translated|
          text = text.gsub(phrase, translated)
        end
      end
      text
    end
  end
end
