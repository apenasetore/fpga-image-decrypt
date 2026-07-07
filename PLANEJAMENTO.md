# Planejamento — Descriptografador de Imagens (DE2/Cyclone II)

Roteiro de implementação do projeto final. Arquitetura decidida: VGA e framebuffer
**100% em VHDL próprio** (IP do University Program não está instalado), framebuffer na
**SRAM de 512KB** da DE2 (dedicada ao vídeo, sem disputar a SDRAM com o código do NIOS),
cliente browser converte a imagem para RGB565 e cifra com XOR em JavaScript
(o NIOS não parseia BMP).

```
Browser (canvas 320x240 → RGB565 LE → XOR JS) --POST /decrypt + X-Key--> NicheStack
NIOS II --IOWR/IORD--> user_HW (XOR 32b) --IOWR--> pixel_writer (Avalon, conduit fb_*)
                                                      | (mesmo clock 50MHz c1)
image_decrypt_top.vhd:  sram_arbiter (slots 50MHz) <--> SRAM 512KB (framebuffer 320x240 RGB565)
                          ^ leitura
                      vga_controller (640x480@60, escala 2x) --> ADV7123 --> Monitor
```

> Convenções importantes (fonte clássica de bugs):
> - `VGA_BLANK` no pino é o **BLANK_N** do ADV7123 (ativo-baixo, '1' = visível); `VGA_SYNC` = SYNC_N, fica em '0'.
> - HS/VS do modo 640x480@60 são **ativos em baixo**.
> - Pixel clock 25 MHz por clock-enable (`pix_half`) — tudo num único domínio de 50 MHz.

---

## ✅ ETAPA 1 — Teste VGA com barras de cores (VALIDADA NA PLACA em 2026-06-10)

> Validação física OK: barras de cores no monitor, 640x480@60. Debug embarcado no
> bitstream: SW0 em cima = tela branca; LEDG0 = heartbeat, LEDG1 = VSYNC, LEDG2 = HSYNC.
> Gravação confiável por linha de comando (o Programmer GUI falhou silenciosamente):
> `quartus_pgm.exe -c "USB-Blaster [USB-0]" -m JTAG -o "p;output_files/image_decrypt.sof"`

- Criado `code/vga/vga_controller.vhd` (sync 640x480@60, CE 25 MHz, barras internas via
  `pattern_sel='1'`, já exporta `pix_half`/`fetch_x`/`fetch_y`/`pixel_in` para a Etapa 2).
- `code/image_decrypt_top.vhd`: portas VGA adicionadas + instância `vga0`.
- `code/image_decrypt.qsf`: registrado `vga/vga_controller.vhd`.
- Compilação completa OK (0 erros). `.sof` em `code/output_files/image_decrypt.sof`
  (cópia de segurança: `ethernet_etapa1_vga_bars.sof`).

**Como testar:** ver seção "Teste da Etapa 1" no fim deste arquivo.

---

## ETAPA 2 — Framebuffer na SRAM + árbitro + escritor de teste

**Já criado (falta integrar):** `code/vga/sram_arbiter.vhd` — árbitro de slots a 50 MHz:
slot de escrita na 1ª metade do pixel (`pix_half='0'`), leitura na 2ª; pulso `WE_N`
seguro (`WE_N='0'` só com slot de escrita ativo E `CLOCK_50='0'`); endereço
`y*320+x` por shifts; handshake `fb_addr[16:0]/fb_data[15:0]/fb_we/fb_ack`
(mesma interface que o `pixel_writer` usará).

**Falta:**
1. Criar `code/vga/fb_test_writer.vhd` — FSM pós-reset que varre os 76800 endereços
   escrevendo um padrão (gradiente + xadrez) via handshake `fb_we/fb_ack` (~6 ms).
2. `image_decrypt_top.vhd`: adicionar portas SRAM (`SRAM_ADDR[17:0]`, `SRAM_DQ[15:0]`,
   `SRAM_CE_N/OE_N/WE_N/UB_N/LB_N` — pinos já estão no qsf) e porta `SW (0 downto 0)`;
   instanciar árbitro + test writer; ligar `pixel_in <= pixel_out` do árbitro;
   `pattern_sel <= SW(0)` (SW0 em cima = barras da Etapa 1, embaixo = framebuffer —
   permite isolar problemas).
3. `image_decrypt.qsf`: `+ VHDL_FILE vga/sram_arbiter.vhd` e `vga/fb_test_writer.vhd`.

**Verificar:** monitor mostra o padrão vindo da SRAM com SW0 embaixo; KEY0 re-preenche.
Ruído/"neve" ⇒ revisar pulso WE_N e captura da leitura.

## ETAPA 3 — Componente Qsys `pixel_writer` + export do clock c1

1. Criar `code/ip/pixel_writer/pixel_writer.vhd` — slave Avalon-MM, `address[1:0]`:

   | Offset | Acesso | Reg |
   |---|---|---|
   | 0x00 | W | `FB_ADDR` (17 bits; zera o auto-incremento) |
   | 0x04 | W | `FB_DATA` (escreve pixel RGB565 e incrementa FB_ADDR) |
   | 0x08 | R | `STATUS` (bit0 = busy) |

   Buffer de 1 com backpressure: escrita em FB_DATA levanta `fb_we`; `waitrequest`
   fica asserido enquanto `fb_we='1'`; o árbitro responde `fb_ack` em ≤2 ciclos.
2. Criar `code/ip/pixel_writer/pixel_writer_hw.tcl` (molde: `code/ip/user_hw/user_hw_hw.tcl`):
   `NAME pixel_writer`, address width 2, porta `waitrequest`, conduit `fb`
   (fb_addr Out 17, fb_data Out 16, fb_we Out 1, fb_ack In 1).
3. **No Qsys (GUI):** Add `pixel_writer_0` (clock←`altpll_0.c1`, reset←`clk_0.clk_reset`,
   `s1`←data_master); **Base = 0x01809060 com lock — NÃO usar Auto-Assign Base
   Addresses** (realocaria user_HW/timer/DM9000A e quebraria o BSP);
   exportar `pixel_writer_0.fb` **e `altpll_0.c1`**; Generate HDL (VHDL).
4. `image_decrypt_top.vhd`: atualizar component/port map do `nios_system` copiando de
   `code/nios_system.cmp`; trocar o clock do árbitro/VGA de `CLOCK_50` para
   `altpll_0_c1_clk` (mesmo domínio do Avalon ⇒ sem CDC); ligar conduit `fb_*` ao
   árbitro (multiplexar com o fb_test_writer por SW, ou removê-lo).
5. BSP: Generate BSP (relê o `.sopcinfo`) → `system.h` ganha
   `PIXEL_WRITER_0_BASE 0x1809060`; endereços existentes não mudam → build.

**Verificar:** bloco temporário no `main()` do C:
`IOWR(PIXEL_WRITER_0_BASE,0,0); for(i=0;i<76800;i++) IOWR(PIXEL_WRITER_0_BASE,1,cor(i));`
→ padrão escrito **pela CPU** aparece no monitor; web server antigo segue de pé.

## ETAPA 4 — Reescrever `user_HW` (XOR 32 bits)

Reescrever `code/ip/user_hw/user_hw.vhd` **mantendo a entidade `user_HW` e as mesmas
portas** (`address[2:0]`, 32 bits) para o `_hw.tcl` e a instância `user_HW_0` do Qsys
continuarem válidos. Mapa (base 0x1809000, span 32):

| Offset | Acesso | Reg |
|---|---|---|
| 0x00 | W | CIPHER_IN |
| 0x04 | W | KEY |
| 0x08 | W | CTRL (bit0 start, bit1 reset) |
| 0x0C | R | PLAIN_OUT = CIPHER_IN xor KEY (registrado no start) |
| 0x10 | R | STATUS (bit0 done; bits 31:1 contador de palavras) |

Qsys: File → Refresh System → Generate HDL → compilar → Generate BSP → build.

**Verificar (printf no nios2-terminal):** KEY=0xDEADBEEF, CIPHER=0x12345678 →
PLAIN deve ser **0xCC99E897**; contador do STATUS incrementa a cada start.

## ETAPA 5 — Software NIOS: rota `POST /decrypt` em streaming

Modificar `code/software/lab7_sw/web_server.c` / `web_server.h`
(`MSG_DECRYPT_DONE`, `MSG_BAD_REQUEST`, `IMG_BYTES 153600`):

1. Acumular `recv()` até `"\r\n\r\n"`; parsear `Content-Length` (deve ser 153600,
   senão responder 400) e `X-Key` (8 dígitos hex → uint32).
2. user_HW: CTRL=2 (reset), escrever KEY; pixel_writer: FB_ADDR=0.
3. **Streaming** (sem buffer de 150KB): processar o resto do 1º buffer (o corpo começa
   junto dos headers) e seguir com `recv()` em loop até somar 153600 bytes;
   manter `carry[3]` com 0–3 bytes residuais (palavras de 32 bits quebram na fronteira
   dos recvs — TCP fragmenta em ~1460 B).
4. Por palavra (montagem **little-endian** `b0|b1<<8|b2<<16|b3<<24`):
   `IOWR CIPHER → IOWR CTRL=1 → IORD PLAIN → IOWR FB_DATA (plain&0xFFFF) →
   IOWR FB_DATA (plain>>16)`. A imagem aparece progressivamente no monitor.
5. `MSG_DECRYPT_DONE` → TXTask responde `200 OK` (+CORS); erros → `400`.
6. **CORS preflight:** o handler OPTIONS deve incluir
   `Access-Control-Allow-Headers: Content-Type, X-Key` — sem isso o browser nem envia
   o POST (curl funciona e browser não: pista clássica).

**Verificar:** `curl -X POST --data-binary @img.bin -H "X-Key: DEADBEEF" http://IP/decrypt`
(gerar `img.bin` de 153600 bytes com script) → `OK` + imagem no monitor; terminal
imprime bytes=153600 e STATUS words=38400.

## ETAPA 6 — Novo cliente `code/index.html`

- `<input type="file">` → canvas `drawImage(img,0,0,320,240)` → `getImageData` →
  RGB565: `v=((r>>3)<<11)|((g>>2)<<5)|(b>>3)`; bytes **LE**: `buf[2i]=v&0xFF; buf[2i+1]=v>>8`.
- XOR coerente com o hardware: chave K → bytes cíclicos
  `[K&0xFF,(K>>8)&0xFF,(K>>16)&0xFF,(K>>24)&0xFF]`, `buf[i]^=kb[i&3]`
  (byte 0 da stream ↔ **LSB** da chave — ponto clássico de erro de endianness).
- `fetch('http://'+ip+'/decrypt', {method:'POST', headers:{'Content-Type':
  'application/octet-stream','X-Key':hex}, body:buf})`.
- Campos: IP da placa, chave hex (8 dígitos), previews (original/cifrada) e status.

**Verificação final ponta-a-ponta:** gravar `.sof` final → rodar `lab7_sw` → IP via
DHCP no `nios2-terminal` → index.html: IP + chave `DEADBEEF` + foto → 200 OK e imagem
nítida no monitor. Repetir com chave errada (ruído colorido = demo da criptografia) e
chave `00000000` (valida o caminho de vídeo sem XOR).

## Riscos mapeados
1. Pulso WE_N da SRAM mal gerado → pixels corrompidos ("neve" fixa).
2. `VGA_BLANK`/`VGA_SYNC` tratados como ativo-alto → tela preta.
3. HS/VS positivos → monitor não sincroniza.
4. Endianness JS×C×HW → testar primeiro com chave `00000000`.
5. Auto-Assign no Qsys → quebra o BSP (base manual 0x1809060 + lock).
6. Projeto sem `.sdc` (TimeQuest reclama) — opcional criar `code/ethernet.sdc` com
   clock de 50 MHz em CLOCK_50 + `derive_pll_clocks`.

## Ao final
Atualizar `ESPECIFICACAO.md`: framebuffer SDRAM → **SRAM 512KB** dedicada; adicionar o
componente `pixel_writer` e o mapa de registradores final do `user_HW`.

---

## Teste da Etapa 1 (fazer agora)

O `.sof` já está compilado (`code/output_files/image_decrypt.sof`, cópia em
`ethernet_etapa1_vga_bars.sof`). Não precisa recompilar nada:

1. Conectar o cabo USB-Blaster e o **monitor VGA** na DE2; ligar a placa.
2. Quartus → **Tools → Programmer** → Add File → `code/output_files/image_decrypt.sof` → **Start**.
3. **Esperado no monitor:** modo 640×480@60 reconhecido e **barras de cores verticais
   de 64px** na ordem branco, amarelo, ciano, verde, magenta, vermelho, azul, preto
   (a sequência repete branco/amarelo no fim da tela — normal, são 10 barras de 64px
   em 640px).
4. Segurar **KEY0** = reset (tela some/volta).
5. Regressão: o NIOS continua igual — se quiser, rodar o software do Lab7
   (`nios2-download -g` + `nios2-terminal`) e conferir que o web server ainda responde.

Se o monitor não sincronizar: conferir cabo/entrada do monitor; se sincronizar mas a
tela ficar preta, o suspeito nº 1 é o `VGA_BLANK` (ativo-baixo).
