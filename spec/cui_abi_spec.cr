require "spec"
require "../src/cui/lib_cui"

describe "CUI struct ABI" do
  it "passes option and result structs the exact size C expects" do
    # CUI appends fields to option structs in minor releases; passing a
    # shorter Crystal struct makes C read whatever follows it on the stack.
    pairs = [
      {"Color", "cui_color"}, {"Size", "cui_size"}, {"Vec2", "cui_vec2"},
      {"Rect", "cui_rect"}, {"SegmentedOpts", "cui_segmented_opts"},
      {"Box", "cui_box"}, {"ButtonOpts", "cui_button_opts"},
      {"TextOpts", "cui_text_opts"}, {"CheckOpts", "cui_check_opts"},
      {"CardOpts", "cui_card_opts"}, {"InputOpts", "cui_input_opts"},
      {"SliderOpts", "cui_slider_opts"}, {"BadgeOpts", "cui_badge_opts"},
      {"AlertOpts", "cui_alert_opts"}, {"ProgressOpts", "cui_progress_opts"},
      {"TabsOpts", "cui_tabs_opts"}, {"DialogOpts", "cui_dialog_opts"},
      {"SelectOpts", "cui_select_opts"}, {"MenuOpts", "cui_menu_opts"},
      {"MenuItemOpts", "cui_menu_item_opts"}, {"ToastOpts", "cui_toast_opts"},
      {"ScrollOpts", "cui_scroll_opts"}, {"SpeedAction", "cui_speed_action"},
      {"SpeedDialOpts", "cui_speed_dial_opts"}, {"MarkdownOpts", "cui_markdown_opts"},
      {"MarkdownResult", "cui_markdown_result"}, {"AppDesc", "cui_app_desc"},
      {"TextMark", "cui_text_mark"}, {"CodeEditorOpts", "cui_code_editor_opts"},
      {"CodeEditorResult", "cui_code_editor_result"}, {"Corners", "cui_corners"},
      {"CanvasResult", "cui_canvas_result"}, {"CanvasOpts", "cui_canvas_opts"},
      {"TextMetrics", "cui_text_metrics"},
    ]

    crystal_sizes = {
      "Color"            => sizeof(LibCui::Color),
      "Size"             => sizeof(LibCui::Size),
      "Vec2"             => sizeof(LibCui::Vec2),
      "Rect"             => sizeof(LibCui::Rect),
      "SegmentedOpts"    => sizeof(LibCui::SegmentedOpts),
      "Box"              => sizeof(LibCui::Box),
      "ButtonOpts"       => sizeof(LibCui::ButtonOpts),
      "TextOpts"         => sizeof(LibCui::TextOpts),
      "CheckOpts"        => sizeof(LibCui::CheckOpts),
      "CardOpts"         => sizeof(LibCui::CardOpts),
      "InputOpts"        => sizeof(LibCui::InputOpts),
      "SliderOpts"       => sizeof(LibCui::SliderOpts),
      "BadgeOpts"        => sizeof(LibCui::BadgeOpts),
      "AlertOpts"        => sizeof(LibCui::AlertOpts),
      "ProgressOpts"     => sizeof(LibCui::ProgressOpts),
      "TabsOpts"         => sizeof(LibCui::TabsOpts),
      "DialogOpts"       => sizeof(LibCui::DialogOpts),
      "SelectOpts"       => sizeof(LibCui::SelectOpts),
      "MenuOpts"         => sizeof(LibCui::MenuOpts),
      "MenuItemOpts"     => sizeof(LibCui::MenuItemOpts),
      "ToastOpts"        => sizeof(LibCui::ToastOpts),
      "ScrollOpts"       => sizeof(LibCui::ScrollOpts),
      "SpeedAction"      => sizeof(LibCui::SpeedAction),
      "SpeedDialOpts"    => sizeof(LibCui::SpeedDialOpts),
      "MarkdownOpts"     => sizeof(LibCui::MarkdownOpts),
      "MarkdownResult"   => sizeof(LibCui::MarkdownResult),
      "AppDesc"          => sizeof(LibCui::AppDesc),
      "TextMark"         => sizeof(LibCui::TextMark),
      "CodeEditorOpts"   => sizeof(LibCui::CodeEditorOpts),
      "CodeEditorResult" => sizeof(LibCui::CodeEditorResult),
      "Corners"          => sizeof(LibCui::Corners),
      "CanvasResult"     => sizeof(LibCui::CanvasResult),
      "CanvasOpts"       => sizeof(LibCui::CanvasOpts),
      "TextMetrics"      => sizeof(LibCui::TextMetrics),
    }

    ext_dir = File.expand_path("../ext/cui", __DIR__)
    tmp_dir = Dir.tempdir
    src_path = File.join(tmp_dir, "chessclub_cui_abi_#{Process.pid}.c")
    bin_path = File.join(tmp_dir, "chessclub_cui_abi_#{Process.pid}")

    c_source = String.build do |io|
      io << "#include <stdio.h>\n#include \"cui.h\"\nint main(void) {\n"
      pairs.each do |entry|
        crystal_name, c_type = entry
        io << "  printf(\"" << crystal_name << " %zu\\n\", sizeof(" << c_type << "));\n"
      end
      io << "  return 0;\n}\n"
    end
    File.write(src_path, c_source)

    begin
      cc = ENV["CC"]? || "cc"
      ok = Process.run(cc, ["-std=c99", "-I", ext_dir, src_path, "-o", bin_path],
        output: Process::Redirect::Close, error: Process::Redirect::Close)
      ok.success?.should be_true

      output_io = IO::Memory.new
      Process.run(bin_path, output: output_io).success?.should be_true
      c_sizes = output_io.to_s.lines.to_h do |line|
        key, value = line.split
        {key, value.to_i}
      end

      pairs.each do |entry|
        crystal_name = entry[0]
        crystal_sizes[crystal_name].should eq(c_sizes[crystal_name])
      end
    ensure
      File.delete?(src_path)
      File.delete?(bin_path)
    end
  end
end
