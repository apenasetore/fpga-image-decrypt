#!/usr/bin/env python3
"""
encrypt_image.py - cifra/decifra uma imagem por XOR para o descriptografador
em FPGA (Projeto Final ELEW33 - DE2).

Gera o arquivo .bin de 153600 bytes (320x240 RGB565 little-endian) que o
cliente enviaria para a placa via `POST /decrypt`. Permite validar TODA a
corrente de endianness (JS x C x HW) AQUI, sem a placa, usando --preview.

Semantica (identica ao hardware user_HW e ao firmware NIOS):
  - imagem redimensionada para 320x240;
  - por pixel:   v = ((r>>3)<<11) | ((g>>2)<<5) | (b>>3)     (RGB565)
  - bytes LE:    buf[2i]   = v & 0xFF                         (byte baixo)
                 buf[2i+1] = (v >> 8) & 0xFF                  (byte alto)
  - chave 32b:   kb = [K&0xFF, (K>>8)&0xFF, (K>>16)&0xFF, (K>>24)&0xFF]
                 buf[i] ^= kb[i & 3]
    (byte 0 da stream  <->  LSB da chave; o NIOS monta a palavra 32b em
     little-endian e o user_HW faz data_word XOR key_word)

XOR e simetrico: a mesma rotina cifra e decifra. O FPGA "decifra" exibindo a
imagem original no monitor; chave errada -> ruido colorido.

Exemplos:
  # cifra foto.jpg com a chave DEADBEEF e ja confere o round-trip num PNG
  python3 encrypt_image.py foto.jpg DEADBEEF cifrada.bin --preview check.png

  # decifra um .bin de volta para PNG (debug)
  python3 encrypt_image.py cifrada.bin DEADBEEF saida.png --decrypt

Requer: Pillow  (pip install pillow)
"""

import argparse
import sys

try:
    from PIL import Image
except ImportError:
    sys.exit("Erro: Pillow nao instalado.  Rode:  pip install pillow")

WIDTH, HEIGHT = 320, 240
IMG_BYTES = WIDTH * HEIGHT * 2  # 153600


def parse_key(s: str) -> int:
    s = s.strip().lower().removeprefix("0x")
    if len(s) > 8 or any(c not in "0123456789abcdef" for c in s):
        sys.exit(f"Erro: chave invalida '{s}' (esperado ate 8 digitos hex)")
    return int(s, 16) & 0xFFFFFFFF


def keybytes(key: int):
    return [key & 0xFF, (key >> 8) & 0xFF, (key >> 16) & 0xFF, (key >> 24) & 0xFF]


def image_to_rgb565_le(path: str) -> bytearray:
    """Carrega imagem -> 320x240 -> bytes RGB565 little-endian (153600 B)."""
    img = Image.open(path).convert("RGB").resize((WIDTH, HEIGHT))
    px = img.load()
    buf = bytearray(IMG_BYTES)
    i = 0
    for y in range(HEIGHT):
        for x in range(WIDTH):
            r, g, b = px[x, y]
            v = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
            buf[i] = v & 0xFF
            buf[i + 1] = (v >> 8) & 0xFF
            i += 2
    return buf


def rgb565_le_to_image(buf: bytes) -> Image.Image:
    """bytes RGB565 LE -> imagem RGB888 (expansao igual a do vga_controller)."""
    img = Image.new("RGB", (WIDTH, HEIGHT))
    px = img.load()
    i = 0
    for y in range(HEIGHT):
        for x in range(WIDTH):
            v = buf[i] | (buf[i + 1] << 8)
            r5 = (v >> 11) & 0x1F
            g6 = (v >> 5) & 0x3F
            b5 = v & 0x1F
            # replica os bits altos nos baixos (mesmo "& 0" do DAC, aproximado)
            px[x, y] = (r5 << 3, g6 << 2, b5 << 3)
            i += 2
    return img


def xor_inplace(buf: bytearray, key: int) -> None:
    kb = keybytes(key)
    for i in range(len(buf)):
        buf[i] ^= kb[i & 3]


def main() -> None:
    ap = argparse.ArgumentParser(description="Cifra/decifra imagem por XOR (RGB565 LE).")
    ap.add_argument("input", help="imagem de entrada (modo cifra) ou .bin (modo --decrypt)")
    ap.add_argument("key", help="chave de 32 bits em hex (ate 8 digitos), ex: DEADBEEF")
    ap.add_argument("output", help="saida: .bin (cifra) ou .png (--decrypt)")
    ap.add_argument("--decrypt", action="store_true",
                    help="le um .bin, aplica XOR e salva PNG (debug)")
    ap.add_argument("--render", action="store_true",
                    help="le um .bin JA em claro (resposta de /decrypt_echo) e "
                         "salva PNG, sem XOR (a 'key' e ignorada)")
    ap.add_argument("--preview", metavar="PNG",
                    help="(modo cifra) salva um PNG do que o monitor mostraria "
                         "ao decifrar com a chave certa - valida o round-trip")
    ap.add_argument("--ip", metavar="IP",
                    help="(modo cifra) IP da placa, para imprimir o comando curl")
    args = ap.parse_args()

    key = parse_key(args.key)

    if args.render:
        with open(args.input, "rb") as f:
            buf = f.read()
        if len(buf) != IMG_BYTES:
            print(f"Aviso: esperado {IMG_BYTES} B, lido {len(buf)} B", file=sys.stderr)
        rgb565_le_to_image(buf).save(args.output)
        print(f"OK: renderizado (sem XOR) -> {args.output}")
        return

    if args.decrypt:
        with open(args.input, "rb") as f:
            buf = bytearray(f.read())
        if len(buf) != IMG_BYTES:
            print(f"Aviso: esperado {IMG_BYTES} B, lido {len(buf)} B", file=sys.stderr)
        xor_inplace(buf, key)  # XOR simetrico = decifra
        rgb565_le_to_image(buf).save(args.output)
        print(f"OK: decifrado -> {args.output}  (chave 0x{key:08X})")
        return

    # modo cifra
    plain = image_to_rgb565_le(args.input)
    cipher = bytearray(plain)
    xor_inplace(cipher, key)

    with open(args.output, "wb") as f:
        f.write(cipher)
    print(f"OK: {args.input} -> {args.output}  ({len(cipher)} bytes, chave 0x{key:08X})")

    if args.preview:
        check = bytearray(cipher)
        xor_inplace(check, key)  # decifra com a chave certa
        rgb565_le_to_image(check).save(args.preview)
        match = (check == plain)
        print(f"Preview (decifrado): {args.preview}  "
              f"[round-trip {'OK' if match else 'FALHOU'}]")

    ip = args.ip or "<IP_DA_PLACA>"
    print("\nEnviar para a placa:")
    print(f'  curl -X POST --data-binary @{args.output} '
          f'-H "X-Key: {key:08X}" http://{ip}/decrypt')


if __name__ == "__main__":
    main()
