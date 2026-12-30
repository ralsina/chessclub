require "spec"
require "../src/chessclub"
require "../src/practice_layout"

module Chessclub
  describe PracticeLayout do
    it "keeps board card and middle column inside vertical budget and horizontal width in wide mode" do
      [{1480, 840}, {1280, 780}, {1400, 960}].each do |width, height|
        [false, true].each do |scenario|
          layout = PracticeLayout.of(width, height, true, scenario)
          layout.wide?.should be_true
          # Board card content plus overhead stays inside top budget.
          (layout.board + PracticeLayout::BOARD_OVERHEAD).should be <= layout.top_budget
          # Middle column: status + moves card (moves_h + card pad 24) + controls + 2 gaps (24).
          middle_total = layout.status_reserve + (layout.moves_h + 24) + layout.controls_reserve + 24
          middle_total.should be <= layout.top_budget
          layout.moves_h.should be >= 80
          layout.panel_h.should be <= layout.top_budget
          # Horizontal fit: board + moves column + coach panel + reserves <= window width.
          (layout.board + PracticeLayout::MOVES_COL_W + PracticeLayout::COACH_COL_W + 110).should be <= width
        end
      end
    end

    it "keeps narrow stacked layout inside content budget with coach present" do
      [{1200, 900}, {1000, 820}, {880, 780}].each do |width, height|
        layout = PracticeLayout.of(width, height, true, true)
        layout.wide?.should be_false
        (layout.top_budget + layout.bottom_coach_h + PracticeLayout::STACK_GAP).should be <= layout.content_budget
        (layout.board + PracticeLayout::BOARD_OVERHEAD).should be <= layout.top_budget
        middle_total = layout.status_reserve + (layout.moves_h + 24) + layout.controls_reserve + 24
        middle_total.should be <= layout.top_budget
        layout.panel_h.should be <= layout.bottom_coach_h
      end
    end
  end

  describe "CoachPanel height budget" do
    it "balloon card + chat scroll card + input block + gaps never exceed allotted height" do
      [450.0_f32, 588.0_f32, 700.0_f32].each do |total_h|
        [20.0_f32, 66.0_f32, 120.0_f32, 190.0_f32, 260.0_f32].each do |balloon_inner|
          [true, false].each do |narrow|
            b = CoachPanel.panel_budget(total_h, balloon_inner, narrow)
            b[:total_needed].should be <= total_h
            b[:chat_h].should be >= 60.0_f32
          end
        end
      end
    end
  end
end
