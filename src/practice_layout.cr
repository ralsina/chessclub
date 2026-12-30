module Chessclub
  # Pure vertical/horizontal budget for the Practice screen so board,
  # moves/controls column and coach panel all fit inside the window and
  # top-align (never re-centering the board when balloon text changes).
  record PracticeLayout,
    wide : Bool,
    board : Int32,
    moves_h : Int32,
    panel_h : Int32,
    content_budget : Int32,
    top_budget : Int32,
    bottom_coach_h : Int32,
    status_reserve : Int32,
    controls_reserve : Int32 do
    WIDE_MIN_W     = 1280
    CHROME_H       =  112
    BOARD_OVERHEAD =   84
    MOVES_COL_W    =  320
    COACH_COL_W    =  300
    MOVES_MAX_H    =  380
    STACK_GAP      =   16
    MOVES_MIN_H    =   64

    def wide? : Bool
      wide
    end

    def self.of(vw : Int32, vh : Int32, has_coach : Bool, scenario : Bool) : PracticeLayout
      content_budget = (vh - CHROME_H).clamp(260, 2000)
      status_reserve = scenario ? 168 : 96
      controls_reserve = scenario ? 180 : 150
      middle_fixed = 24 + 24 # moves card vertical pad + two column gaps of 12

      if has_coach && vw >= WIDE_MIN_W
        top_budget = content_budget
        board_h_max = top_budget - BOARD_OVERHEAD
        board_w_max = vw - MOVES_COL_W - COACH_COL_W - 110
        board = {board_h_max, board_w_max, 640}.min.clamp(180, 640)
        moves_max = top_budget - status_reserve - controls_reserve - middle_fixed
        moves_h = moves_max.clamp(MOVES_MIN_H, MOVES_MAX_H)
        PracticeLayout.new(true, board, moves_h, top_budget, content_budget, top_budget, 0, status_reserve, controls_reserve)
      else
        bottom_coach_h = 0
        if has_coach
          bottom_coach_h = (content_budget * 0.22).to_i.clamp(130, 180)
        end
        top_budget = has_coach ? (content_budget - bottom_coach_h - STACK_GAP) : content_budget
        board_h_max = top_budget - BOARD_OVERHEAD
        board_w_max = vw - MOVES_COL_W - 96
        board = {board_h_max, board_w_max, 640}.min.clamp(160, 640)
        moves_max = top_budget - status_reserve - controls_reserve - middle_fixed
        moves_h = moves_max.clamp(MOVES_MIN_H, MOVES_MAX_H)
        panel_h = has_coach ? bottom_coach_h : 0
        PracticeLayout.new(false, board, moves_h, panel_h, content_budget, top_budget, bottom_coach_h, status_reserve, controls_reserve)
      end
    end
  end
end
