=======================================================================
 DESCRIPTOGRAFADOR DE IMAGENS EM FPGA
 Projeto Final - ELEW33 (Laboratorio de Logica Reconfiguravel) - UTFPR
=======================================================================

Autores:  Etore Maloso Tronconi
          Gabriel Yudi Harada

Placa:    Altera DE2 (FPGA Cyclone II EP2C35F672C6)

Repositorio completo (codigo + relatorio + diagramas + slides):
  https://github.com/apenasetore/fpga-image-decrypt

O QUE O PROJETO FAZ
-------------------
Um PC cifra uma imagem (320x240, RGB565) por XOR e a envia por HTTP
(POST /decrypt + header X-Key) para a placa. O Nios II (uC/OS-II +
NicheStack, Ethernet DM9000A) recebe os dados em streaming, o hardware
customizado user_HW descriptografa cada palavra de 32 bits (XOR), e os
pixels sao gravados via pixel_writer no framebuffer em SRAM, exibido
continuamente por um controlador VGA em VHDL (640x480@60, escala 2x).
Chave correta -> imagem no monitor; chave errada -> ruido colorido.

O relatorio completo esta em relatorio/relatorio.pdf (fonte .tex na
mesma pasta; compilar com "pdflatex relatorio.tex", 2 passes).

=======================================================================
 MAPA DE ARQUIVOS
=======================================================================

Raiz:
  README.TXT             - este arquivo
  ESPECIFICACAO.md       - especificacao academica original (NOTA: a
                           arquitetura de video descrita la mudou; o
                           que vale e o PLANEJAMENTO.md e o relatorio)
  PLANEJAMENTO.md        - roteiro de implementacao em 6 etapas
  relatorio/             - relatorio final (relatorio.tex / .pdf)
  diagramas/             - diagramas UMLet (.uxf) + arquitetura.png
  slides/                - apresentacao Beamer (apresentacao.tex/.pdf)
  DE2_User_Manual.pdf    - manual da placa (NAO versionado no git;
                           baixar no site da Terasic se necessario)

code/  (projeto Quartus + Qsys + software):
  image_decrypt.qpf/.qsf - projeto Quartus II 13.0sp1 e pinagem
  image_decrypt_top.vhd  - TOP-LEVEL VHDL (instancia Qsys + video)
  nios_system.qsys       - sistema Qsys: Nios II, SDRAM, on-chip RAM,
                           timer, JTAG UART, sysid, DM9000A_IF,
                           user_HW (XOR) e pixel_writer
  nios_system.sopcinfo   - descricao do sistema para gerar o BSP
  ip/user_hw/            - user_hw.vhd (XOR Avalon-MM, base 0x1809000)
                           + user_hw_hw.tcl + testbench user_hw_tb.vhd
  ip/pixel_writer/       - pixel_writer.vhd (escritor de framebuffer,
                           base 0x1809060) + pixel_writer_hw.tcl
  ip/DM9000A_IF/         - IP da interface Ethernet (herdado)
  vga/vga_controller.vhd - controlador VGA 640x480@60 (VHDL proprio)
  vga/sram_arbiter.vhd   - arbitro da SRAM (framebuffer, slots 50 MHz)
  vga/fb_test_writer.vhd - preenche padrao de teste no boot
  software/lab7_sw/      - aplicacao Nios II:
      web_server.c/.h        servidor HTTP (threads RX/TX, /decrypt)
      network_utilities.c    MAC/IP (IP estatico ou DHCP)
      dm9000a.c/.h           driver do chip Ethernet DM9000A
  software/lab7_sw_bsp/  - BSP gerado (HAL + uC/OS-II + NicheStack)
  tools/encrypt_image.py - cifra/decifra imagens (Python 3 + Pillow)
  output_files/          - bitstream compilado (image_decrypt.sof)
  index.html             - cliente HTML LEGADO do Lab7 (nao usado;
                           o envio atual e via encrypt_image.py + curl)
  DE2-Ethernet-master/   - projeto de REFERENCIA (exemplo original de
                           web server na DE2; nao faz parte do build)
  README.md              - guia de build/execucao em Markdown

Arquivos GERADOS (nao editar; podem ser regenerados): code/db/,
code/incremental_db/, code/nios_system/, code/output_files/,
code/software/lab7_sw_bsp/.

=======================================================================
 PRE-REQUISITOS
=======================================================================
- Altera Quartus II 13.0 SP1 com Nios II EDS (Cyclone II nao e
  suportado em versoes mais novas)
- Placa Altera DE2 + cabo USB-Blaster + monitor VGA + cabo Ethernet
- Python 3 com Pillow no PC (pip install pillow)

=======================================================================
 PASSO A PASSO DE RECONSTRUCAO
=======================================================================

1) GERAR O SISTEMA QSYS
   - Abrir code/nios_system.qsys no Qsys (Quartus II 13.0sp1)
   - Generate HDL (VHDL)
   - IMPORTANTE: NAO usar "Auto-Assign Base Addresses" (as bases sao
     travadas; realocar quebra o system.h/BSP)

2) COMPILAR O QUARTUS
   - Abrir code/image_decrypt.qpf
   - Processing > Start Compilation
   - Gera code/output_files/image_decrypt.sof

3) PROGRAMAR O FPGA
   - Tools > Programmer > adicionar image_decrypt.sof > Start
   - ou por linha de comando:
     quartus_pgm -c "USB-Blaster [USB-0]" -m JTAG -o "p;output_files/image_decrypt.sof"
   - Teste rapido: ao ligar, o framebuffer mostra um padrao de teste
     (gradientes + xadrez); SW0 alterna barras de cores; LEDG0 pisca.

4) GERAR E COMPILAR O BSP (Nios II Command Shell)
     cd code/software
     nios2-bsp ucosii lab7_sw_bsp ../../nios_system.sopcinfo \
       --set hal.sys_clk_timer timer_0 \
       --set hal.enable_lightweight_device_driver_api false \
       --set hal.max_file_descriptors 32 \
       --default_sections_mapping sdram_0
     cd lab7_sw_bsp && make
   (se o BSP ja existe no repositorio, basta o make)

5) COMPILAR A APLICACAO
     cd code/software/lab7_sw && make

6) BAIXAR E RODAR
     nios2-download -g lab7_sw.elf
     nios2-terminal          (em outro shell; mostra o IP e os logs)

7) REDE (configuracao atual: IP ESTATICO)
   - A placa usa 192.168.50.50/24 (USE_STATIC_IP=1 em web_server.h)
   - Conectar o cabo Ethernet direto no PC e configurar o PC com um
     IP fixo na mesma sub-rede, ex.: 192.168.50.10 / 255.255.255.0
   - Alternativa DHCP: definir USE_STATIC_IP 0 em web_server.h,
     recompilar (passo 5) e conectar a placa num roteador/modem com
     DHCP; o IP concedido aparece no nios2-terminal

8) ENVIAR UMA IMAGEM
     cd code/tools
     python3 encrypt_image.py foto.jpg DEADBEEF cifrada.bin --preview check.png
     curl -X POST --data-binary @cifrada.bin -H "X-Key: DEADBEEF" \
          http://192.168.50.50/decrypt
   - Resposta esperada: 200 OK ("OK") e a imagem no monitor VGA
   - Teste sem monitor: rota /decrypt_echo devolve os 153600 bytes
     descriptografados (conferir com encrypt_image.py --render)
   - Teste de transporte puro: chave 00000000 (XOR identidade)

=======================================================================
 EVOLUCOES PLANEJADAS (onde mudar)
=======================================================================
- Cifra mais complexa que XOR: reescrever o miolo de
  code/ip/user_hw/user_hw.vhd (mantendo entidade e mapa de
  registradores DATA_IN/KEY_IN/DATA_OUT/STATUS), ajustar
  userhw_xor() em web_server.c (consultar o flag READY se o novo
  algoritmo levar mais de 1 ciclo) e a transformacao equivalente em
  tools/encrypt_image.py. Qsys/BSP/HTTP/video nao mudam.
- DHCP com modem/roteador: USE_STATIC_IP 0 em
  code/software/lab7_sw/web_server.h + recompilar a aplicacao.
