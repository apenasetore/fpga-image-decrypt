-- sram_arbiter.vhd
-- Arbitro da SRAM de 512KB da DE2 (IS61LV25616, 256K x 16, assincrona, 10ns)
-- usada como framebuffer 320x240 RGB565 (76800 palavras de 16 bits).
--
-- A SRAM e single-port, entao o acesso e dividido em "slots" de 20 ns
-- dentro do periodo de cada pixel (40 ns = 2 ciclos de 50 MHz),
-- demarcados pelo pix_half do vga_controller:
--
--   CLOCK_50:  | 1a metade (pix_half=0) | 2a metade (pix_half=1) |
--              |   SLOT ESCRITA (CPU)   |   SLOT LEITURA (VGA)   |
--   SRAM_ADDR: [ wr_addr registrado     ][ rd_addr registrado    ]
--   SRAM_OE_N:   1                        0
--   SRAM_WE_N:   pulso (ver abaixo)       1
--   SRAM_DQ:     dirigido com wr_data     Z (SRAM dirige)
--
-- Escrita - pulso seguro de WE_N: o endereco/dado sao registrados na borda
-- que inicia o slot, e WE_N so vai a '0' enquanto (slot de escrita ativo E
-- CLOCK_50='0'), ou seja, um pulso de ~10 ns centrado no fim do slot, com
-- o endereco estavel antes da descida e depois da subida de WE_N.
-- WE_N combinacional direto corromperia celulas vizinhas durante a troca
-- de endereco (sintoma classico: "neve" de pixels fixos na tela).
--
-- Leitura - pre-busca de 1 pixel: o vga_controller fornece fetch_x/fetch_y
-- do PROXIMO pixel; o endereco e registrado na borda do meio do periodo
-- (inicio do slot de leitura) e o dado da SRAM (tAA=10ns) chega em
-- pixel_out (passagem combinacional de SRAM_DQ) a tempo de ser amostrado
-- pelo vga_controller na borda que encerra o periodo do pixel.
--
-- Porta de escrita (handshake, mesma interface do pixel_writer da Etapa 3):
-- quem escreve segura fb_we='1' com fb_addr/fb_data estaveis; o arbitro
-- aceita a escrita no inicio do slot de escrita e pulsa fb_ack por 1 ciclo.
-- Taxa maxima: 1 escrita por pixel (25 M escritas/s).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sram_arbiter is
    port (
        clk50     : in  std_logic;
        reset_n   : in  std_logic;

        -- vindos do vga_controller
        pix_half  : in  std_logic;
        fetch_x   : in  std_logic_vector(8 downto 0);   -- 0..319
        fetch_y   : in  std_logic_vector(7 downto 0);   -- 0..239
        pixel_out : out std_logic_vector(15 downto 0);  -- liga em pixel_in do vga_controller

        -- porta de escrita no framebuffer (fb_test_writer / pixel_writer)
        fb_addr   : in  std_logic_vector(16 downto 0);  -- 0..76799 (y*320+x)
        fb_data   : in  std_logic_vector(15 downto 0);  -- pixel RGB565
        fb_we     : in  std_logic;
        fb_ack    : out std_logic;

        -- pinos da SRAM (nomes casam com o .qsf)
        SRAM_ADDR : out std_logic_vector(17 downto 0);
        SRAM_DQ   : inout std_logic_vector(15 downto 0);
        SRAM_CE_N : out std_logic;
        SRAM_OE_N : out std_logic;
        SRAM_WE_N : out std_logic;
        SRAM_UB_N : out std_logic;
        SRAM_LB_N : out std_logic
    );
end sram_arbiter;

architecture rtl of sram_arbiter is

    signal rd_addr    : unsigned(16 downto 0) := (others => '0');
    signal wr_addr    : std_logic_vector(16 downto 0) := (others => '0');
    signal wr_data    : std_logic_vector(15 downto 0) := (others => '0');
    signal wr_pending : std_logic := '0';
    signal ack_r      : std_logic := '0';

    -- fb_addr do proximo pixel = y*320 + x = (y<<8) + (y<<6) + x (sem multiplicador)
    signal fetch_addr : unsigned(16 downto 0);

begin

    fetch_addr <= resize(unsigned(fetch_y) & "00000000", 17)    -- y*256
                + resize(unsigned(fetch_y) & "000000", 17)      -- y*64
                + resize(unsigned(fetch_x), 17);                -- + x

    process (clk50)
    begin
        if rising_edge(clk50) then
            if reset_n = '0' then
                rd_addr    <= (others => '0');
                wr_pending <= '0';
                ack_r      <= '0';
            else
                if pix_half = '1' then
                    -- borda que encerra o periodo do pixel: inicia o slot
                    -- de ESCRITA; aceita uma escrita pendente, se houver
                    if fb_we = '1' then
                        wr_addr    <= fb_addr;
                        wr_data    <= fb_data;
                        wr_pending <= '1';
                        ack_r      <= '1';
                    else
                        wr_pending <= '0';
                        ack_r      <= '0';
                    end if;
                else
                    -- borda do meio do periodo: inicia o slot de LEITURA
                    -- com o endereco do proximo pixel
                    rd_addr <= fetch_addr;
                    ack_r   <= '0';
                end if;
            end if;
        end if;
    end process;

    fb_ack <= ack_r;

    -- multiplexacao dos slots (pix_half='0' = slot de escrita,
    -- pix_half='1' = slot de leitura)
    SRAM_ADDR <= '0' & std_logic_vector(rd_addr) when pix_half = '1'
                 else '0' & wr_addr;

    SRAM_DQ   <= wr_data when (pix_half = '0' and wr_pending = '1')
                 else (others => 'Z');

    SRAM_OE_N <= '0' when pix_half = '1' else '1';

    -- pulso de escrita: somente na 2a metade (CLOCK_50='0') do slot de
    -- escrita, com endereco/dado ja estaveis ha ~10 ns
    SRAM_WE_N <= '0' when (pix_half = '0' and wr_pending = '1' and clk50 = '0')
                 else '1';

    SRAM_CE_N <= '0';
    SRAM_UB_N <= '0';
    SRAM_LB_N <= '0';

    -- leitura: SRAM_DQ vai direto ao vga_controller, que amostra na borda
    -- que encerra o periodo do pixel
    pixel_out <= SRAM_DQ;

end rtl;
