# Projeto Final — Descriptografador de Imagens em Hardware

**Disciplina:** ELEW33 — Laboratórios de Sistemas Digitais
**Plataforma:** Altera DE-2 (FPGA Cyclone II) / processador NIOS II
**Equipe:** Etore Maloso Tronconi / Gabriel Yudi Harada
**Data:** 2026-06-01

---

## 1. Sumário

Projeto final de Lógica Reconfigurável, realizado na placa DE-2. O sistema recebe uma imagem
criptografada pela rede, a descriptografa em hardware e a exibe em um monitor VGA. Diferentemente
de uma solução em software, o algoritmo de descriptografia é implementado em nível de hardware,
no FPGA Cyclone II, enquanto o processador NIOS II cuida da comunicação de rede e do controle do
fluxo de dados. Os principais componentes são:

- NIOS II + SDRAM + Timer (sistema gerado no Qsys);
- Ethernet DM9000A + pilha TCP/IP (NicheStack) + DHCP;
- Servidor HTTP em duas threads (RXTask / TXTask) sobre sockets TCP;
- Hardware customizado `user_HW` (slave Avalon-MM de 32 bits) com o algoritmo de descriptografia XOR;
- Protocolo de envio de imagem + chave (`POST /decrypt`);
- Framebuffer em SDRAM (320×240 RGB565) escrito pelo NIOS;
- Controlador VGA 640×480 (escala 2×) com saída pelo DAC ADV7123;
- Cliente HTML no PC, responsável por enviar a imagem via HTTP POST.

---

## 2. Objetivo

Construir um **descriptografador de imagens** em uma única placa DE-2, no qual:

1. O **PC** (cliente) envia, via **HTTP/TCP** para a placa, uma **imagem criptografada** acompanhada
   de uma **chave** de descriptografia.
2. O **NIOS II**, executando um **servidor TCP/IP**, recebe os dados e os repassa ao **hardware
   customizado (`user_HW`)**.
3. O `user_HW` aplica o **algoritmo de descriptografia XOR** inteiramente em hardware, processando
   palavras de 32 bits.
4. O resultado descriptografado volta ao NIOS, que o grava em um **framebuffer na SDRAM**.
5. O **controlador VGA** lê o framebuffer e exibe a imagem em um **monitor**. A imagem original
   surgindo corretamente na tela é o próprio sinal de sucesso da operação — não há devolução do
   arquivo ao cliente.



---

## 3. Arquitetura geral

Fluxo de dados de ponta a ponta:

![Diagrama de arquitetura](diagramas/arquitetura.png)

Em resumo, os dados percorrem o caminho **PC → Ethernet (DM9000A) → NIOS II → `user_HW` →
SDRAM (framebuffer) → controlador VGA → monitor**. O NIOS II atua como orquestrador: trata a
conexão de rede, alimenta o hardware de descriptografia palavra a palavra e escreve o resultado no
framebuffer, de onde o controlador VGA varre a imagem continuamente para a saída.

---

## 4. Projetos anteriores

Este projeto possui um fluxo semelhante ao de um trabalho de referência que implementava a
criptografia e a descriptografia de uma mensagem com os algoritmos RSA/AES entre **duas placas
FPGA**: cada placa rodava um servidor TCP no NIOS II e um cliente externo enviava a mensagem para
uma placa criptografar e para a outra descriptografar, devolvendo o arquivo ao cliente ao final.

A partir desse fluxo, foram feitas três adaptações: Usa-se apenas uma placa, que realiza
somente a descriptografia, o algoritmo passa a ser o XOR em hardware, no lugar do
RSA/AES e a saída deixa de ser a devolução do arquivo ao cliente e passa a ser a exibição
da imagem em um monitor VGA. Mantém-se, porém, a base comum: NIOS II como servidor TCP/IP,
hardware customizado como acelerador e um cliente no PC iniciando a operação.

---

## 5. Módulos

### 5.1. Arquivos VHDL (hardware)

- **`user_HW`** — código em VHDL com a implementação do algoritmo de descriptografia XOR. É um
  **slave Avalon-MM de 32 bits** que recebe a imagem criptografada e a chave vindas do NIOS e
  retorna a imagem descriptografada. O mapa de registradores é:

### 5.2. Arquivos .C (software NIOS II)

- **`web_socket`** — implementa o servidor em duas threads. A thread de recepção (**RXTask**) recebe,
  via protocolo HTTP (`POST /decrypt`), a imagem mais a chave, escreve as palavras no `user_HW`
  (via `IOWR`), lê o resultado descriptografado (via `IORD`) e o grava no framebuffer da SDRAM
  para exibição no VGA. Ao concluir, sinaliza a thread de transmissão (**TXTask**), por uma caixa
  de mensagens (OSMbox). A **TXTask** envia ao cliente a confirmação de que a imagem foi
  descriptografada e exibida no VGA com sucesso (`HTTP 200 OK`).
- **`network_utilities`** — contém a configuração da pilha **NicheStack**, incluindo o **DHCP** usado
  para a placa obter um IP na rede local, além das rotinas auxiliares de inicialização do socket
  servidor.

---

## 6. Hardware da DE-2 (VGA e periféricos)

A placa DE-2 é baseada no FPGA **Cyclone II** e oferece os periféricos necessários ao projeto: a
**SDRAM de 8 MB** (usada como framebuffer), o controlador **Ethernet DM9000A** e a saída **VGA**
por meio do DAC de vídeo **ADV7123**.

### 6.1. Controlador VGA

A saída de vídeo é gerada diretamente pelo FPGA: os sinais de sincronismo horizontal (HS) e
vertical (VS) são produzidos pela lógica no Cyclone II, e o DAC triplo de 10 bits **ADV7123**
converte os dados digitais RGB em sinais analógicos para o conector D-SUB de 16 pinos. O modo de
operação é o **VGA 640×480 @ 60 Hz**, cujo *pixel clock* é de **25 MHz**.

O controlador VGA varre continuamente o framebuffer e gera, a cada linha e quadro, os intervalos
de sincronismo, *back porch*, exibição e *front porch* exigidos pelo monitor. Como o framebuffer é
armazenado em **320×240**, aplica-se uma **escala de 2×** (cada pixel é replicado em um bloco 2×2)
para preencher a resolução de 640×480.

Serão usados os **IP cores do Altera University Program**:

- **Pixel Buffer DMA Controller** — lê o framebuffer na SDRAM por DMA e o entrega como *stream* de
  vídeo (Avalon-ST);
- **VGA Controller** — recebe o *stream* e gera os sinais HS/VS/RGB para os pinos do ADV7123.

### 6.2. Framebuffer

O framebuffer reside na **SDRAM** e armazena a imagem em **320×240 pixels no formato RGB565**
(16 bits por pixel). Ele é **escrito pelo NIOS II** à medida que o `user_HW` devolve cada palavra
descriptografada, e **lido pelo controlador VGA** durante a varredura da tela. Como cada palavra de
32 bits do `user_HW` corresponde a dois pixels RGB565, são gravadas 38 400 palavras por imagem
(320 × 240 / 2).

---

## 7. Fluxo de ferramentas e execução

O projeto utiliza o fluxo padrão da Altera/Intel para sistemas com NIOS II:

1. **Quartus** — projeto de topo, atribuição de pinos (VGA, Ethernet e SDRAM), compilação e geração
   do arquivo `.sof` de configuração do FPGA.
2. **Qsys (Platform Designer)** — instância do sistema NIOS II junto dos demais componentes:
   controlador de SDRAM, Timer, a interface da Ethernet (PIO/tri-state para o DM9000A), o
   `user_HW` conectado como componente **Avalon-MM** e os cores de vídeo do University Program
   (**Pixel Buffer DMA Controller** e **VGA Controller**).
3. **NIOS II Software / Eclipse** — geração do **BSP** (com a pilha NicheStack e o DHCP), `build all`
   do software de aplicação, gravação do `.sof` na placa pelo **Programmer** e execução via
   **NIOS II Hardware**.
4. **Cliente no PC** — página HTML que realiza o `POST /decrypt` enviando a imagem criptografada e a
   chave para o IP que a placa recebeu do servidor DHCP.

Em operação, basta a placa estar conectada à rede local (obtendo IP via DHCP) e o cliente HTML
apontar para esse IP; ao enviar a imagem e a chave, a descriptografia é feita em hardware e o
resultado aparece imediatamente no monitor VGA.
