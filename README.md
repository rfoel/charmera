# Charmera

App de iOS para importar as fotos e os vídeos da Kodak Charmera para o Fotos do iPhone, por cabo USB.

<p>
  <img src="screenshots/grade.png" width="260" alt="Grade com as fotos e os vídeos do cartão, agrupados por dia, e o botão Importar">
  <img src="screenshots/visualizador.png" width="260" alt="Uma foto aberta em tela cheia, com a data no estilo do carimbo da câmera">
  <img src="screenshots/escuro.png" width="260" alt="A grade no modo escuro, com todos os itens já importados">
</p>

As capturas usam imagens de teste geradas por computador, não fotos da câmera.

## O que o app faz

- Lista as fotos e os vídeos do cartão, agrupados por dia.
- Importa para o Fotos tudo o que ainda não foi importado, com um toque. O que já entrou fica marcado e não entra de novo.
- Grava a data de captura no EXIF de cada foto, sem recomprimir a imagem.
- Converte os vídeos de AVI para `.mov` (HEVC com áudio AAC), com a data gravada no arquivo.
- Abre fotos e vídeos em tela cheia, com zoom nas fotos.

Depois de importados, as fotos e os vídeos ficam na biblioteca do iPhone como qualquer outro. Um app de backup, como o Google Fotos, envia os arquivos já com a data certa.

## Por que um app só para isso

A Charmera se conecta como um pendrive comum, e os arquivos dela têm três particularidades:

- **As fotos ficam soltas em `DCIM/`**, sem a subpasta `100XXXXX` que o padrão das câmeras pede. No Mac, o ImageCaptureCore reconhece o cartão como câmera, mas não lista nenhum arquivo.
- **As fotos não têm EXIF.** A única data é a do arquivo no cartão, e ela não acompanha a foto em uploads e backups.
- **Os vídeos são AVI em Motion JPEG**, com áudio PCM. O iOS não lê AVI e o Fotos não aceita o formato.

O app lê a pasta do cartão diretamente, pelo seletor de pastas do iOS, e resolve os outros dois pontos na importação.

### A câmera, em números

| | |
|---|---|
| USB | Armazenamento em massa, chip Generalplus (`1b3f:8301`), USB 2.0 |
| Cartão | exFAT |
| Fotos | JPEG de 1440×1080, em `DCIM/PICT0000.jpg`, `PICT0001.jpg`… |
| Vídeos | AVI Motion JPEG de 1440×1080 a 30 fps, áudio PCM mono de 16 kHz, em `DCIM/MOVI0000.avi`… |

## Como usar

1. Ligue a câmera no iPhone pelo cabo USB.
2. Abra o app, toque em **Escolher pasta** e selecione o cartão da câmera (o volume inteiro ou a pasta `DCIM`).
3. Toque em **Importar**.

O app guarda a pasta escolhida. Se não a encontrar na conexão seguinte, ou depois de formatar o cartão, ele pede para escolher de novo.

As fotos entram com a data que a câmera gravou, então vale acertar o relógio da Charmera antes de fotografar.

## Como compilar

Precisa do Xcode 27 e de um iPhone com iOS 26.5 ou mais novo.

1. Abra `Charmera.xcodeproj`.
2. No alvo Charmera, troque o time de assinatura e o identificador do app pelos seus.
3. Escolha o seu iPhone e rode.

O simulador não enxerga a câmera. Para testar nele, aponte a variável de ambiente `CHARMERA_FOLDER` para uma pasta do Mac com a mesma estrutura do cartão.

## Organização do código

- `Charmera/`: as telas (SwiftUI) e a gravação no Fotos.
- `CharmeraKit/`: a leitura do cartão, o leitor de AVI, a conversão de vídeo e o EXIF. É um pacote Swift e roda no Mac.

Para rodar os testes do pacote:

```sh
cd CharmeraKit
swift test
```

## Aviso

Projeto pessoal, sem vínculo com a Kodak. Kodak e Charmera são marcas dos seus respectivos donos.
