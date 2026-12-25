require "spec"
require "../src/lang"

module Chessclub
  describe Lang do
    it "starts in English and falls back to the key when untranslated" do
      Lang.code = "en"
      Lang.t("Latest games").should eq("Latest games")
      Lang.t("a string no language knows").should eq("a string no language knows")
    end

    it "translates every key in every language" do
      reference = Lang::ES.keys.sort!
      Lang::PT.keys.sort!.should eq(reference)
      Lang::FR.keys.sort!.should eq(reference)
      Lang::DE.keys.sort!.should eq(reference)
    end

    it "translates to each language, unknown keys staying English" do
      samples = {
        "es" => {"Latest games", "Últimas partidas"},
        "pt" => {"Latest games", "Últimas partidas"},
        "fr" => {"Latest games", "Dernières parties"},
        "de" => {"Latest games", "Neueste Partien"},
      }
      samples.each do |code, (key, expected)|
        Lang.code = code
        Lang.t(key).should eq(expected)
        Lang.t("a string no language knows").should eq("a string no language knows")
      end
      Lang.code = "en"
    end

    it "substitutes %{names} into the translated text" do
      Lang.code = "es"
      Lang.t("move %{n} of %{m}", n: 3, m: 87).should eq("jugada 3 de 87")
      Lang.t("White %{a}%", a: "75.2").should eq("Blancas 75.2%")
      Lang.code = "de"
      Lang.t("move %{n} of %{m}", n: 3, m: 87).should eq("Zug 3 von 87")
      Lang.code = "en"
      Lang.t("move %{n} of %{m}", n: 3, m: 87).should eq("move 3 of 87")
    end

    it "ignores a language code it does not know" do
      Lang.code = "fr"
      Lang.code.should eq("fr")
      Lang.code = "qq"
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
      Lang.code = "pt"
      Lang.coach_instruction.should contain("Portuguese")
      Lang.code = "fr"
      Lang.coach_instruction.should contain("French")
      Lang.code = "de"
      Lang.coach_instruction.should contain("German")
      Lang.code = "en"
    end

    it "translates the endings the sites word themselves, per language" do
      checks = {
        "es" => {"VaughnArden_29 won on time", "VaughnArden_29 ganó por tiempo"},
        "pt" => {"VaughnArden_29 won on time", "VaughnArden_29 venceu no tempo"},
        "fr" => {"VaughnArden_29 won on time", "VaughnArden_29 a gagné au temps"},
        "de" => {"VaughnArden_29 won on time", "VaughnArden_29 gewann auf Zeit"},
      }
      checks.each do |code, (incoming, expected)|
        Lang.code = code
        Lang.outcome(incoming).should eq(expected)
        # Nothing the vocabulary does not cover comes through unchanged.
        Lang.outcome("some other ending").should eq("some other ending")
      end
      Lang.code = "es"
      Lang.outcome("White wins").should eq("Ganan las blancas")
      Lang.code = "en"
      Lang.outcome("VaughnArden_29 won on time").should eq("VaughnArden_29 won on time")
    end
  end
end
