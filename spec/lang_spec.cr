require "spec"
require "../src/lang"

module Chessclub
  describe Lang do
    it "starts in English and falls back to the key when untranslated" do
      Lang.code = "en"
      Lang.t("Latest games").should eq("Latest games")
      Lang.t("a string no language knows").should eq("a string no language knows")
    end

    it "translates to Spanish, unknown names staying English" do
      Lang.code = "es"
      Lang.t("Latest games").should eq("Últimas partidas")
      Lang.t("as White").should eq("con blancas")
      Lang.t("a string no language knows").should eq("a string no language knows")
      Lang.code = "en"
    end

    it "substitutes %{names} into the translated text" do
      Lang.code = "es"
      Lang.t("move %{n} of %{m}", n: 3, m: 87).should eq("jugada 3 de 87")
      Lang.t("White %{a}%", a: "75.2").should eq("Blancas 75.2%")
      Lang.code = "en"
      Lang.t("move %{n} of %{m}", n: 3, m: 87).should eq("move 3 of 87")
    end

    it "ignores a language code it does not know" do
      Lang.code = "fr"
      Lang.code.should eq("en")
      Lang.code = nil
      Lang.code.should eq("en")
      Lang.code = "es"
      Lang.code.should eq("es")
      Lang.code = "en"
    end

    it "tells the coach which language to answer in" do
      Lang.code = "en"
      Lang.coach_instruction.should be_empty
      Lang.code = "es"
      Lang.coach_instruction.should contain("Spanish")
      Lang.code = "en"
    end

    it "translates the endings the sites word themselves" do
      Lang.code = "es"
      Lang.outcome("VaughnArden_29 won on time").should eq("VaughnArden_29 ganó por tiempo")
      Lang.outcome("Bencornus resigned").should eq("Bencornus abandonó")
      Lang.outcome("White wins").should eq("Ganan las blancas")
      Lang.outcome("Draw").should eq("Tablas")
      # Nothing the vocabulary does not cover comes through unchanged.
      Lang.outcome("some other ending").should eq("some other ending")
      Lang.code = "en"
      Lang.outcome("VaughnArden_29 won on time").should eq("VaughnArden_29 won on time")
    end
  end
end
