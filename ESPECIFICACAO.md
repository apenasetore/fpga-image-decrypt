# Projeto Final — Descriptografador de Imagens em Hardware

**Disciplina:** ELEW33 — Laboratórios de Sistemas Digitais
**Plataforma:** Altera DE-2 / processador NIOS II
**Equipe:** Etore Maloso Tronconi / Gabriel Yudi Harada
**Data:** 2026-06-01

---

## 1. Sumário

Projeto final de Lógica Reconfigurável, realizado na placa DE-2. O sistema descriptografa
imagens em hardware e as exibe em um monitor VGA. Componentes:

- NIOS II + SDRAM + Timer (sistema Qsys)
- Ethernet DM9000A + pilha TCP/IP (NicheStack) + DHCP
- Servidor HTTP em duas threads (RXTask/TXTask) com sockets
- Hardware customizado `user_HW` (slave Avalon-MM, 32 bits) com o algoritmo de
  descriptografia XOR
- Protocolo de envio de imagem + chave (`POST /decrypt`)
- Framebuffer em SDRAM (320×240 RGB565) escrito pelo NIOS
- Controlador VGA 640×480 (escala 2×) + DAC ADV7123
- Cliente HTML no PC (envio via HTTP POST)

**Parâmetros fixados da imagem:** entrada máxima **320×240 pixels, RGB565 (16 bpp)** ≈ **150 KB**.

---

## 2. Objetivo

Construir um **descriptografador de imagens** no qual:

1. O **PC** (cliente) envia, via **HTTP/TCP** para a placa, uma **imagem criptografada**
   acompanhada de uma **chave** de descriptografia.
2. O **NIOS II**, executando um **servidor TCP/IP em uma thread**, recebe os dados e os
   repassa ao **hardware customizado (`user_HW`)**.
3. O `user_HW` aplica o **algoritmo de descriptografia XOR** inteiramente em hardware,
   processando palavras de 32 bits.
4. O resultado descriptografado volta ao NIOS, que o grava em um **framebuffer na SDRAM**.
5. O **controlador VGA** lê o framebuffer e exibe a imagem em um **monitor**, sinalizando
   o sucesso da operação.

---

## 3. Arquitetura geral

Fluxo de dados de ponta a ponta:

![Diagrama de arquitetura](diagramas/arquitetura.png)

---

## 4. Descrição dos módulos

### 4.1 Módulos de Hardware (VHDL / Verilog)

| Módulo | Linguagem | Função |
|---|---|---|
| `EthernetExample` (top-level) | VHDL | Topo do sistema; mapeia pinos (clock, reset, SDRAM, Ethernet, Flash e os pinos VGA_R/G/B, VGA_HS, VGA_VS, VGA_CLK, VGA_BLANK, VGA_SYNC) para a instância `nios_system`. |
| `nios_system` (Qsys) | Verilog gerado | Sistema integrado: NIOS II, controlador SDRAM, DM9000A_IF, Timer, JTAG UART, System ID, `user_HW` e controlador VGA, interligados via barramento Avalon-MM. |
| `user_HW` | VHDL | Hardware customizado (slave Avalon-MM de 32 bits) que aplica o XOR com a chave (descriptografia). Ver §5.1. |
| `DM9000A_IF` | Verilog | IP de interface com o controlador Ethernet DM9000A. |
| Controlador VGA | VHDL | Gera sincronismo horizontal/vertical (640×480 @ 60 Hz), lê o framebuffer na SDRAM e envia RGB ao DAC de vídeo ADV7123 da DE-2. |

### 4.2 Módulos de Software (C, NIOS II)

| Arquivo | Função |
|---|---|
| `web_server.c` | Programa principal. Cria as tasks µC/OS-II; implementa **RXTask** (socket TCP na porta 80: `socket`/`bind`/`listen`/`accept`/`recv`, parse HTTP) e **TXTask** (`send` da resposta). Contém as rotinas de acesso ao `user_HW` (`IOWR_32DIRECT`/`IORD_32DIRECT`) e a escrita do framebuffer VGA. |
| `web_server.h` | Configuração de IP (DHCP), prioridades das tasks, tamanho de pilha, tipos de mensagem RX→TX. |
| `network_utilities.c` | Configuração de rede (MAC, IP, DHCP). |
| `dm9000a.c` / `dm9000a.h` / `dm9000a_regs.h` | Driver do controlador Ethernet DM9000A. |
| `alt_error_handler.c/.h` | Tratamento de erros do µC/OS-II. |
| `index.html` (cliente PC) | Página com JavaScript que carrega a imagem, monta o corpo (cabeçalho + chave + bytes cifrados) e envia via `POST /decrypt`. |

### 4.3 Interação com o Sistema Operacional

O software roda sobre **µC/OS-II** com a pilha TCP/IP **NicheStack (InterNiche)**:

- **Tasks / threads:** `WSInitialTask` inicializa a rede e cria as duas threads
  **RXTask** (recepção) e **TXTask** (transmissão), com prioridades distintas
  (`RX_PRIO`, `TX_PRIO`).
- **Sincronização entre threads:** *mailbox* (`OSMboxPost`/`OSMboxPend`) para passar a
  mensagem da RX para a TX, e semáforo (`OSSemPost`/`OSSemPend`) para confirmação (ACK).
- **Sockets BSD-like:** a NicheStack expõe `socket`, `bind`, `listen`, `accept`, `recv`,
  `send`, `close`.
- **DHCP:** o endereço IP da placa é obtido automaticamente do roteador na inicialização.
- **Acesso a hardware:** macros HAL `IOWR_32DIRECT`/`IORD_32DIRECT` mapeiam leituras e
  escritas Avalon-MM nos registradores do `user_HW` (base `USER_HW_0_BASE`).

---

## 5. Detalhes de implementação

### 5.1 Hardware customizado `user_HW` — mapa de registradores (32 bits)

O `user_HW` é um *slave* Avalon-MM com `address(2 downto 0)`, `writedata(31:0)` e
`readdata(31:0)` — ou seja, **todos os registradores são de 32 bits**. Cumpre o requisito de
**no mínimo dois registradores de escrita e dois de leitura**:

| Offset (byte) | Endereço (`address`) | Tipo | Nome | Função |
|---|---|---|---|---|
| 0x00 | `000` | **Escrita** | `CIPHER_IN` | Palavra de 32 bits da imagem **criptografada** (2 pixels RGB565 por escrita). |
| 0x04 | `001` | **Escrita** | `KEY` | Chave de 32 bits da descriptografia. |
| 0x08 | `010` | **Escrita** | `CTRL` | `bit0 = start` (processa), `bit1 = reset` do bloco. |
| 0x0C | `011` | **Leitura** | `PLAIN_OUT` | Palavra de 32 bits **descriptografada** (resultado). |
| 0x10 | `100` | **Leitura** | `STATUS` | `bit0 = done`; demais bits = contador de palavras processadas. |

> Registradores de **escrita**: `CIPHER_IN`, `KEY`, `CTRL` (3 ≥ 2 ✅)
> Registradores de **leitura**: `PLAIN_OUT`, `STATUS` (2 ≥ 2 ✅)

**Algoritmo (XOR):**

```
PLAIN_OUT = CIPHER_IN XOR KEY
```

A chave de 32 bits é aplicada por palavra; opcionalmente pode ser **rotacionada** a cada
palavra para chaves efetivas maiores que 32 bits. O bloco processa **uma palavra de
32 bits por ciclo de clock**, sinalizando `STATUS.done` ao concluir. Por ser puramente
combinacional + registrador de saída, é simples e barato em área — adequado ao Cyclone.

### 5.2 Protocolo de comunicação (HTTP / Sockets)

- **Rota:** `POST /decrypt`.
- **Corpo da requisição:** cabeçalho mínimo (`largura` ≤ 320, `altura` ≤ 240, `tamanho` em
  bytes) + `chave` (4 bytes) + *payload* da imagem cifrada em **RGB565**.
- **Tamanho máximo do payload:** **320×240×2 = 153.600 bytes (~150 KB)**. A imagem é recebida
  em **blocos** (loop de `recv`) e encaminhada palavra a palavra ao `user_HW`, sem
  bufferizar a imagem inteira na pilha. Pixels já descriptografados vão direto ao
  framebuffer na SDRAM.
- **Resposta (TXTask):** `200 OK` com status de sucesso. A imagem em si é exibida na VGA,
  não retornada ao PC.
- **CORS:** cabeçalhos `Access-Control-Allow-*` e tratamento de `OPTIONS`.

### 5.3 Fluxo de processamento no NIOS II

1. **RXTask** aceita a conexão e recebe `POST /decrypt` (imagem cifrada + chave).
2. Escreve a chave: `IOWR_32DIRECT(USER_HW_0_BASE, KEY_OFS, key)`.
3. Para cada palavra de 32 bits da imagem:
   - `IOWR_32DIRECT(..., CIPHER_IN_OFS, word)`
   - `IOWR_32DIRECT(..., CTRL_OFS, START)` (pulso de start)
   - `plain = IORD_32DIRECT(..., PLAIN_OUT_OFS)`
   - grava `plain` no **framebuffer** (SDRAM), na posição do pixel correspondente.
4. Ao terminar, posta mensagem para a **TXTask**, que responde sucesso ao PC.
5. O **controlador VGA** já está varrendo o framebuffer continuamente → a imagem
   descriptografada aparece no monitor.

### 5.4 Saída de vídeo (VGA)

- **Resolução de saída:** 640×480 @ 60 Hz (clock de pixel ~25,175 MHz).
- **Imagem de entrada:** **320×240, RGB565 (16 bpp)**, exibida **escalada 2×** (cada pixel
  vira um bloco 2×2) preenchendo os 640×480 da tela.
- **Framebuffer:** região reservada na SDRAM de **153.600 bytes (~150 KB)** — 320×240
  pixels × 2 bytes. A SDRAM de 8 MB acomoda código + framebuffer com folga.
- **DAC:** ADV7123 da DE-2 (sinais `VGA_R/G/B`, `VGA_HS`, `VGA_VS`, `VGA_BLANK`, `VGA_SYNC`,
  `VGA_CLK`).
- **Sinalização de sucesso:** a própria imagem na tela; opcionalmente LEDs/displays de 7
  segmentos indicando "imagem recebida / descriptografada".

---

## 6. Cumprimento dos requisitos do enunciado

| # | Requisito | Como é atendido |
|---|---|---|
| 1 | Interface operacional **TCP/IP** | DM9000A + pilha NicheStack, IP via DHCP |
| 2 | Comunicação via **Sockets** | `socket`/`bind`/`listen`/`accept`/`recv`/`send` nas threads RX/TX |
| 3 | Interfaceamento com periférico | **VGA** (controlador + DAC ADV7123) |
| 4 | Hardware do usuário, ≥2 reg. escrita + ≥2 reg. leitura, todos 32 bits | `user_HW`: `CIPHER_IN`, `KEY`, `CTRL` (W) + `PLAIN_OUT`, `STATUS` (R) |
| 5 | Comunicação plataforma ↔ servidor/outra plataforma | PC (cliente HTTP) ↔ DE-2 (servidor) |
