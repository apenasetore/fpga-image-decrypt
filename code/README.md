# Descriptografador de Imagens em FPGA (DE2 / Cyclone II)

Projeto final de ELEW33 (UTFPR). Um PC cifra uma imagem 320x240 RGB565 por XOR
e a envia por HTTP (`POST /decrypt` + header `X-Key`) para a placa DE2. O NIOS II
(uC/OS-II + NicheStack) recebe em streaming, o hardware customizado `user_HW`
descriptografa cada palavra de 32 bits, e os pixels vao pelo `pixel_writer` ->
`sram_arbiter` -> framebuffer na SRAM -> `vga_controller` -> monitor VGA.
Chave correta = imagem no monitor; chave errada = ruido colorido.

> Este projeto evoluiu do Lab7 (web server + processador de strings). O
> `user_HW` foi reescrito como XOR e todo o subsistema de video em VHDL e novo.
> O relatorio completo esta em `../relatorio/relatorio.pdf`.

## Requisitos

- Altera Quartus II 13.0sp1 (com NIOS II EDS)
- Placa Altera DE2 (Cyclone II) com cabo USB-Blaster
- Monitor VGA + cabo Ethernet
- Python 3 + Pillow no PC (`pip install pillow`)

## Estrutura do projeto

```
code/
  image_decrypt.qpf         # Projeto Quartus
  image_decrypt.qsf         # Pin assignments
  image_decrypt_top.vhd     # Top-level VHDL (NIOS + DM9000A + video)
  nios_system.qsys          # QSYS: NIOS II + SDRAM + DM9000A + Timer
                            #       + user_HW (XOR) + pixel_writer
  ip/
    DM9000A_IF/             # Interface Ethernet DM9000A (IP core)
    user_hw/                # user_HW: descriptografador XOR (base 0x1809000)
    pixel_writer/           # escritor de framebuffer (base 0x1809060)
  vga/
    vga_controller.vhd      # VGA 640x480@60 (escala 2x do framebuffer 320x240)
    sram_arbiter.vhd        # arbitro da SRAM (slots de escrita/leitura)
    fb_test_writer.vhd      # padrao de teste no boot
  software/
    lab7_sw/                # Codigo C do NIOS II
      web_server.c          # Servidor HTTP (RX/TX threads, /decrypt)
      web_server.h          # IP estatico/DHCP, prioridades, IMG_BYTES
      network_utilities.c   # Config de rede (MAC, IP, DHCP)
      dm9000a.c/h           # Driver do chip Ethernet DM9000A
    lab7_sw_bsp/            # BSP gerado (HAL + uC/OS-II + NicheStack)
  tools/
    encrypt_image.py        # cifra/decifra imagens (gera o .bin p/ envio)
  index.html                # cliente HTML LEGADO do Lab7 (nao usado)
  DE2-Ethernet-master/      # projeto de referencia (nao faz parte do build)
```

## Passo a passo para rodar

### 1. Gerar o sistema NIOS (QSYS)

1. Abrir Quartus II
2. **Tools > Qsys** (ou abrir `nios_system.qsys` direto)
3. Clicar **Generate HDL** (deixar VHDL selecionado)
4. Fechar Qsys

**Atencao:** NAO usar *Auto-Assign Base Addresses* — as bases dos perifericos
sao travadas (`user_HW` 0x1809000, `pixel_writer` 0x1809060); realocar quebra
o `system.h`/BSP.

![Qsys 1](img/qsys1.png)
![Qsys 2](img/qsys2.png)
![Qsys 3](img/qsys3.png)

### 2. Compilar o projeto Quartus (gerar o .sof)

1. **File > Open Project** > selecionar `image_decrypt.qpf`
2. **Processing > Start Compilation** (Ctrl+L)
3. Esperar compilar (pode demorar uns minutos)
4. O arquivo `output_files/image_decrypt.sof` sera gerado

### 3. Programar o FPGA

1. Conectar o cabo USB-Blaster na DE2 e ligar a placa
2. **Tools > Programmer** > adicionar `output_files/image_decrypt.sof` > **Start**

Ou por linha de comando:

```bash
quartus_pgm -c "USB-Blaster [USB-0]" -m JTAG -o "p;output_files/image_decrypt.sof"
```

**Teste rapido do video:** ao programar, o monitor VGA deve mostrar o padrao
de teste do framebuffer (gradientes + xadrez). `SW0` alterna para barras de
cores; `LEDG0` pisca (heartbeat); `KEY0` reseta e repreenche o padrao.

![Programmer](img/programmer.png)

### 4. Criar e compilar o BSP (primeira vez)

Abrir o **NIOS II Software** (Eclipse):

- Gerar o BSP (botao direito no projeto > Nios II > Generate BSP)
- Build BSP (botao direito no BSP > Build Project)
- Build Project (botao direito no app > Build Project)

![Generate BSP](img/bsp_generate.png)
![Build BSP](img/bsp_build.png)
![Build Project](img/project_build.png)

OU pelo **NIOS II Command Shell**:

```bash
cd <caminho-do-projeto>/code/software

# Criar o BSP (ucosii com NicheStack)
nios2-bsp ucosii lab7_sw_bsp ../../nios_system.sopcinfo \
  --set hal.sys_clk_timer timer_0 \
  --set hal.enable_lightweight_device_driver_api false \
  --set hal.max_file_descriptors 32 \
  --default_sections_mapping sdram_0

# Compilar o BSP
cd lab7_sw_bsp
make
```

**Se o BSP ja existe** (clonado do repo), basta:
```bash
cd software/lab7_sw_bsp
make
```

### 5. Compilar o software do NIOS II

```bash
cd software/lab7_sw
make
```

### 6. Fazer download do software para a placa

```bash
nios2-download -g software/lab7_sw/lab7_sw.elf
```

![Download NIOS](img/nios_download.png)

### 7. Rede e terminal

Em outro terminal NIOS II Command Shell:

```bash
nios2-terminal
```

**Configuracao atual: IP estatico** (`USE_STATIC_IP 1` em `web_server.h`).
A placa usa `192.168.50.50/24`; conecte o cabo Ethernet direto no PC e
configure o PC com IP fixo na mesma sub-rede (ex.: `192.168.50.10`,
mascara `255.255.255.0`).

**Alternativa DHCP:** definir `USE_STATIC_IP 0` em `web_server.h`, recompilar
(passo 5) e conectar a placa num roteador/modem com DHCP ativo; o IP concedido
aparece no `nios2-terminal`.

O terminal deve mostrar o IP e:
```
Web Server started with RX + TX threads.
```

### 8. Enviar uma imagem cifrada

```bash
cd tools

# cifra foto.jpg com a chave DEADBEEF (e confere o round-trip em check.png)
python3 encrypt_image.py foto.jpg DEADBEEF cifrada.bin --preview check.png

# envia para a placa
curl -X POST --data-binary @cifrada.bin -H "X-Key: DEADBEEF" \
     http://192.168.50.50/decrypt
```

Resposta esperada: `200 OK` e a imagem aparece no monitor VGA. Testes uteis:

- **Chave `00000000`** (XOR identidade): valida o transporte sem cifra.
- **`POST /decrypt_echo`**: devolve os 153600 bytes descriptografados ao PC
  (validar com `encrypt_image.py --render`), sem precisar do monitor.
- **`GET http://192.168.50.50/`**: pagina de status embutida.

> `index.html` e o cliente legado do Lab7 (processador de strings) e nao
> funciona com as rotas atuais; o envio suportado e via `encrypt_image.py`
> + `curl`.

## Autores

- Etore Maloso Tronconi
- Gabriel Yudi Harada
