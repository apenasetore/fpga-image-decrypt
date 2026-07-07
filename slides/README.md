# Slides de apresentação

Apresentação de status do projeto final (Beamer / LaTeX).

## Compilar

```bash
cd slides
latexmk -pdf apresentacao.tex      # recomendado (roda os passes necessários)
# ou
pdflatex apresentacao.tex          # rodar 2x (sumário/TOC e referências)
```

Gera `apresentacao.pdf`.

## Foto da placa

O slide "Evidência: VGA validada na placa" tem um `\includegraphics` comentado.
Coloque a foto (ex.: `barras_vga.jpg`) nesta pasta e descomente a linha.

## Pacotes necessários

`beamer`, `babel` (brazil), `tikz` (`arrows.meta`, `positioning`), `xcolor`, `lmodern`.
Numa instalação TeX Live completa já vêm todos.
