# Baixaí

App de Mac para baixar vídeo, áudio e fotos: cola o link, ele mostra o que vai baixar e baixa
com `yt-dlp` (vídeo e áudio) ou `gallery-dl` (fotos e carrosséis).

## Instalar ou atualizar

```sh
./build.sh
```

Compila numa pasta temporária e instala em `/Applications/Baixaí.app`.
Precisa do Xcode Command Line Tools e de `yt-dlp` e `gallery-dl` (Homebrew).

## Arquivos

- `main.swift`: o app inteiro (SwiftUI).
- `Info.plist`: identidade do app.
- `icon.swift`: gera o ícone (`icon-1024.png` e `AppIcon.icns`).
