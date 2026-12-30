require "./cui"
require "./llm"
require "./move_links"

module Chessclub
  # The coach's place on a screen: the face with its word balloon, the
  # conversation, and where to ask. The game review and the trends view
  # both show it; what differs between them — what the balloon says, the
  # line under the input, what there is to copy — is handed in as blocks.
  class CoachPanel
    # The player's speech bubble in the chat: the accent, well diluted.
    USER_BUBBLE = LibCui::Color.new(r: 245_u8, g: 158_u8, b: 11_u8, a: 26_u8)

    # Selectable-text groups: selecting in one stands down the other's selection.
    BALLOON_GROUP = 1_u32
    CHAT_GROUP    = 2_u32

    # What the balloon shows: the text, and whether it is markdown.
    alias Entry = Tuple(String, Bool)?

    NO_ENTRY = nil.as(Entry)
    NO_TEXT  = nil.as(String?)

    # A balloon taller than this scrolls inside itself, so it can never
    # push the input off the window.
    BALLOON_CAP = 190.0

    # The coach may be replaced with the conversation it belongs to.
    property coach : Coach?
    getter face : CoachFace

    # What the balloon says: the text, and whether it is markdown. Nil
    # leaves the balloon to the "reading" spinner.
    property balloon : Proc(Entry) = -> { NO_ENTRY }

    # The line under the input: what a question will be about.
    property note_line : -> String = -> { "" }

    # Everything the coach has said, for the copy dialog; nil hides the
    # copy button.
    property copy_source : Proc(String?) = -> { NO_TEXT }

    # The empty conversation's two lines, and the input's hint.
    property placeholder_title : String = Lang.t("Ask the coach about this position.")
    property placeholder_body : String = Lang.t("It sees the board, the engine's verdicts and its lines — ask why a move was bad, or what to play instead.")
    property input_hint : String = Lang.t("Ask about this move…")
    # Why there is no coach, when there is none.
    property coach_off_note : String?
    # Set while the conversation must wait (the trends batch is still
    # judging): the placeholder explains, and the input is disabled.
    property locked : String? = nil

    # The column's width, for the message list inside it.
    @width : Int32 = 0
    @balloon_h : Float64 = 66.0
    @copy_open : Bool = false
    @copy_text : String? = nil
    @copy_buffer : Bytes = Bytes.new(16_384)
    # The text under the editor's selection, when there is one — the
    # copy-selection button appears while it is set.
    @copy_selection_text : String? = nil
    @chat_buffer : Bytes = Bytes.new(1024)
    # A question typed while the coach is busy: held here and sent as soon
    # as the current reply lands, never silently dropped on Enter.
    @pending_question : String? = nil
    # The game's moves, one per ply, when the screen has a game to jump
    # around in: the coach's text then links every move it names. Empty
    # leaves the text as plain markdown.
    property moves : Array(String) = [] of String
    # The move on the board, to prefer when a move's name is ambiguous.
    property current_ply : Int32 = 0
    # What a click on a move does.
    property on_move : Proc(Int32, Nil)? = nil

    # Whether the chat box holds the keyboard: the screens that answer
    # to keys stand down while it does, so typing "n" does not also
    # jump the game to its next key moment.
    getter? input_focused : Bool = false

    # Follow the conversation: the last entry's place in the scroll, and
    # whether to bring it to the top of the view.
    @chat_last_top : Float64 = 0.0
    @chat_follow : Bool = false

    def initialize(@coach : Coach?, @coach_off_note : String? = nil)
      @face = CoachFace.new
    end

    # Brings the newest entry's top to the top of the view on the next
    # draw, so a long reply starts where the reader is looking.
    def follow! : Nil
      @chat_follow = true
    end

    # The coach's column, `width` by `height` points. On a narrow window
    # (`narrow`) the line under the input goes: there is no room for it.
    # Chat scroll height and total content estimate that keep balloon
    # card, chat card, input row(s) and column gaps inside `total_h`, so
    # the panel's own height never fluctuates with balloon text length.
    def self.panel_budget(total_h : Number, balloon_inner : Number, narrow : Bool) : {chat_h: Float32, total_needed: Float32}
      total = total_h.to_f32
      capped_inner = balloon_inner.to_f32.clamp(0.0_f32, BALLOON_CAP.to_f32)
      balloon_card = {capped_inner, 56.0_f32}.max + 18.0_f32         # max with face height; pad_y 9 top/bottom
      input_block = narrow ? 38.0_f32 : 62.0_f32                     # input row (+ note row when !narrow)
      gaps = narrow ? 20.0_f32 : 30.0_f32                            # 2 or 3 column gaps of 10
      fixed = balloon_card + input_block + gaps + 24.0_f32 + 6.0_f32 # + chat card pad + safety
      chat_h = (total - fixed).clamp(60.0_f32, total)
      total_needed = balloon_card + (chat_h + 24.0_f32) + input_block + gaps
      {chat_h: chat_h, total_needed: total_needed}
    end

    def draw(screen : Cui::Frame, width : Int32, height : Number, narrow : Bool) : Nil
      # The balloon's inner height is measured (one frame behind, which
      # settles instantly), the chat gets what is left of a FIXED total
      # height budget, and a balloon past the cap scrolls inside itself.
      # Because outer height is fixed, balloon changes never move other
      # columns in a surrounding row.
      @width = width
      capped = @balloon_h > BALLOON_CAP
      budget = self.class.panel_budget(height, @balloon_h, narrow)
      messages_h = budget[:chat_h]

      screen.fixed_box(LibCui::Dir::Column, width, gap: 10, height: height.to_f32) do
        screen.row(gap: 10, align: 1) do
          @face.draw(screen)
          screen.fixed_box(LibCui::Dir::Column, width - 78, gap: 0) do
            screen.card(pad_x: 12, pad_y: 9) do
              screen.selectable_text(BALLOON_GROUP) do
                if capped
                  screen.scroll(id: "balloon", height: BALLOON_CAP) do
                    draw_balloon(screen)
                  end
                else
                  draw_balloon(screen)
                end
              end
              @balloon_h = screen.last_rect.h.to_f64
            end
          end
          # The coach's words: select and copy in a dialog.
          if copy_source.call
            if screen.icon_button(Cui::CUI_ICON_COPY, Lang.t("Copy the coach's text"))
              fill_copy_buffer
              @copy_open = true
            end
          end
        end
        screen.card(pad: 12) do
          screen.scroll(id: "chat", height: messages_h) do
            screen.selectable_text(CHAT_GROUP) do
              messages = @coach.try(&.messages)
              if messages && !messages.empty?
                draw_messages(screen, messages)
              else
                draw_placeholder(screen, width, messages_h)
              end
            end
          end
        end
        draw_input(screen, narrow)
      end
    end

    # The copy dialog, when it is open.
    def draw_copy_dialog(screen : Cui::Frame) : Nil
      return unless @copy_open

      screen.dialog(Lang.t("Copy the coach's text"), pointerof(@copy_open)) do
        result = screen.code_editor("coach-copy", @copy_buffer, height: 420.0_f32)
        @copy_selection_text = selection_text(result)
        screen.dialog_footer do
          screen.spacer
          # Selecting text summons a button that copies exactly that;
          # without the selection the button copies everything.
          if text = @copy_selection_text
            screen.copy_button(text, "coach-copy-selection")
          end
          if text = @copy_text
            screen.copy_button(text, "coach-copy-all")
          end
          @copy_open = false if screen.button(Lang.t("Close"))
        end
      end
    end

    private def draw_balloon(screen : Cui::Frame) : Nil
      if entry = balloon.call
        content, markdown = entry
        if markdown
          screen.markdown("coach-balloon", content)
        else
          screen.text(content, color: screen.token_color(LibCui::Token::TextSecondary))
        end
        return
      end

      if @coach.try(&.thinking?)
        screen.row(gap: 8) do
          screen.spinner(12)
          screen.text(Lang.t("reading the game…"), nowrap: true,
            color: screen.token_color(LibCui::Token::TextMuted))
        end
      end
    end

    # The selection dialog's buffer, filled once per opening.
    private def fill_copy_buffer : Nil
      text = copy_source.call || return

      @copy_text = text
      # A long conversation outgrows the buffer: it grows with it, keeping
      # room for the NUL terminator CUI's editor requires.
      needed = text.bytesize + 1
      if needed > @copy_buffer.size
        @copy_buffer = Bytes.new(Math.max(needed, @copy_buffer.size * 2))
      end
      @copy_buffer.fill(0)
      text.to_slice.copy_to(@copy_buffer)
    end

    # The editor's selection, as text. The editor reports its caret and
    # the selection's other end as byte offsets into the buffer.
    private def selection_text(result : LibCui::CodeEditorResult) : String?
      return if result.anchor == result.cursor

      from = {result.anchor, result.cursor}.min.clamp(0, @copy_buffer.size)
      to = {result.anchor, result.cursor}.max.clamp(from, @copy_buffer.size)
      to > from ? String.new(@copy_buffer[from, to - from]) : nil
    end

    # A move as it is written in the coach's text: a piece letter and a
    # square, a pawn move, or castling, with its check or mate mark.
    # The coach's words with the moves in them clickable. Every word is
    # its own node: a text node takes the width it is given, so a whole
    # phrase in one would push the next link onto a line of its own.
    private def draw_answer(screen : Cui::Frame, content : String) : Nil
      content.split(/\n\s*\n/).each do |paragraph|
        text = paragraph.strip
        next if text.empty?

        if text.starts_with?("### ")
          screen.heading(text.lchop("### ").strip, 4)
          next
        end
        text.split('\n').each do |line|
          line = line.strip
          next if line.empty?

          screen.row(wrap: true, gap: 4) do
            MoveLinks.of(line, @moves, @current_ply).each do |piece|
              if ply = piece.ply
                if screen.link(piece.text) && (handler = @on_move)
                  handler.call(ply) unless screen.text_selection_dragging?
                end
              else
                screen.text(piece.text, color: screen.token_color(LibCui::Token::Foreground))
              end
            end
          end
        end
      end
    end

    private def draw_messages(screen : Cui::Frame, messages : Array(Coach::ChatMessage)) : Nil
      screen.fixed_box(LibCui::Dir::Column, @width - 24, gap: 12) do
        messages.each_with_index do |message, index|
          # Where the last entry starts, in content coordinates: the
          # bottom of whatever came before it, plus the gap between
          # entries. Rectangles are in screen coordinates, so the scroll's
          # own offset has to come back on.
          if index == messages.size - 1 && index > 0
            previous = screen.last_rect
            @chat_last_top = (previous.y + previous.h + 12 + screen.scroll_offset("chat")).to_f64
          end
          if message.role == "user"
            # The player's words sit on the right, on a chip tinted with
            # the accent, so the two voices are unmistakable at a glance.
            screen.row(align: 3) do
              screen.row(background_color: USER_BUBBLE, radius: 9.0_f32,
                pad_x: 10, pad_y: 7, gap: 0) do
                screen.text(message.content,
                  color: screen.token_color(LibCui::Token::Foreground))
              end
            end
          elsif message.role == "error"
            screen.text(message.content, color: screen.token_color(LibCui::Token::Warning))
          else
            if @moves.empty?
              screen.markdown("coach-#{index}", message.content)
            else
              draw_answer(screen, message.content)
            end
          end
        end
        if @coach.try(&.thinking?)
          screen.row(gap: 8) do
            screen.spinner(14)
            screen.text("thinking…", nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
          end
        end
      end

      # Asked or answered: bring the newest entry's top to the top of the
      # view, so a long reply starts where the reader is looking.
      if @chat_follow
        screen.scroll_to("chat", messages.size > 1 ? @chat_last_top : 0.0)
        @chat_follow = false
      end
    end

    private def draw_placeholder(screen : Cui::Frame, width : Int32, height : Number) : Nil
      if @coach
        screen.fixed_box(LibCui::Dir::Column, width - 24, gap: 10, height: height.to_f32 - 24) do
          if @coach.try(&.thinking?)
            screen.spacer
            screen.row(gap: 8) do
              screen.spinner(14)
              screen.text("thinking…", nowrap: true, color: screen.token_color(LibCui::Token::TextMuted))
            end
            screen.spacer
          elsif text = locked
            screen.spacer
            screen.icon(Cui::CUI_ICON_CLOCK, 26)
            screen.text(text, color: screen.token_color(LibCui::Token::TextSecondary))
            screen.spacer
          else
            screen.spacer
            screen.icon(Cui::CUI_ICON_MESSAGE_SQUARE, 26)
            screen.text(placeholder_title)
            screen.text(placeholder_body, color: screen.token_color(LibCui::Token::TextMuted))
            screen.spacer
          end
        end
      else
        screen.fixed_box(LibCui::Dir::Column, width - 24, gap: 10, height: height.to_f32 - 24) do
          screen.spacer
          screen.icon(Cui::CUI_ICON_MESSAGE_SQUARE, 26)
          screen.text(Lang.t("The coach is off."))
          screen.text(Lang.t("%{note}: set --llm-base-url and --llm-model, or --llm-provider jimmy for the free chatjimmy.ai coach (see --help), in ~/.config/chessclub/config.yml or the environment.", note: coach_off_note || Lang.t("no endpoint configured")),
            color: screen.token_color(LibCui::Token::TextMuted))
          screen.spacer
        end
      end
    end

    def pending_question : String?
      @pending_question
    end

    # Accepts a question from the input box. Returns :asked (sent now),
    # :queued (held for when the current reply lands), :empty or :no_coach
    # — so the caller knows whether to clear the text buffer.
    def submit_question(text : String) : Symbol
      cleaned = text.strip
      return :empty if cleaned.empty?

      coach = @coach || return :no_coach
      if coach.thinking?
        @pending_question = cleaned
        :queued
      else
        coach.ask(cleaned)
        follow!
        :asked
      end
    end

    def flush_pending_question : Nil
      text = @pending_question || return
      coach = @coach || return
      return if coach.thinking?

      @pending_question = nil
      coach.ask(text)
      follow!
    end

    private def draw_input(screen : Cui::Frame, narrow : Bool) : Nil
      if @coach
        flush_pending_question
        screen.row(gap: 6) do
          result = screen.text_input("chat-input", @chat_buffer, input_hint, disabled: !locked.nil?, grow: true)
          @input_focused = true if result.focused?
          @input_focused = false if result.blurred?
          clicked = screen.icon_button(Cui::CUI_ICON_SEND, "Send", disabled: !locked.nil?)
          submit_from_buffer if (result.submitted? || clicked) && locked.nil?
        end
        draw_input_note_row(screen) unless narrow
      else
        draw_disabled_input(screen)
      end
    end

    private def submit_from_buffer : Nil
      length = @chat_buffer.index(0_u8) || @chat_buffer.size
      outcome = submit_question(String.new(@chat_buffer[0, length]))
      @chat_buffer.fill(0_u8) if outcome.in?(:asked, :queued)
    end

    private def draw_input_note_row(screen : Cui::Frame) : Nil
      screen.row(gap: 8, align: 2) do
        info_text = @pending_question ? Lang.t("Question queued — sending as soon as the coach finishes…") : note_line.call
        screen.text(info_text, nowrap: true, grow: true,
          color: screen.token_color(LibCui::Token::TextMuted))
        if screen.text_selection?
          if screen.icon_button(Cui::CUI_ICON_COPY, Lang.t("Copy selected text"))
            screen.copy_text_selection
          end
        end
      end
    end

    private def draw_disabled_input(screen : Cui::Frame) : Nil
      screen.row(gap: 6) do
        screen.text_input("chat-input", @chat_buffer, input_hint, disabled: true, grow: true)
        screen.icon_button(Cui::CUI_ICON_SEND, "Send (the coach is off)", disabled: true)
      end
    end
  end
end
