import QtTest
import "../lib/ClientIcons.js" as ClientIcons

// Runs in the QML engine, whose regular expressions differ from Node's.
TestCase {
  name: "ClientIcons"

  function test_titleWords_ignores_symbols_data() {
    return [
      { tag: "spinner", title: "⠋ Building", words: "Building" },
      { tag: "next spinner frame", title: "⠙ Building", words: "Building" },
      { tag: "star spinner", title: "✳ Building…", words: "Building" },
      { tag: "emoji", title: "🔥 Building ❤️", words: "Building" },
      { tag: "nerd font icons", title: "\uf120 Building \udb80\udc01", words: "Building" },
      { tag: "digits", title: "Building 45%", words: "Building 45" },
      { tag: "accents", title: "Émile – Señal", words: "Émile Señal" },
      { tag: "cyrillic", title: "⠋ Привет, мир", words: "Привет мир" },
      { tag: "japanese", title: "日本語「設定」", words: "日本語 設定" },
      { tag: "korean", title: "● 한국어", words: "한국어" },
      { tag: "arabic", title: "✶ مرحبا", words: "مرحبا" },
      { tag: "hindi", title: "⠋ हिन्दी", words: "हिन्दी" }
    ]
  }

  function test_titleWords_ignores_symbols(data) {
    compare(ClientIcons.titleWords(data.title), data.words)
  }
}
