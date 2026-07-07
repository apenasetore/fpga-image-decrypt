-- pixel_writer.vhd
-- Slave Avalon-MM que permite ao NIOS II escrever pixels no framebuffer
-- da SRAM (via conduit fb_* ligado ao sram_arbiter no top-level).
--
-- Mapa de registradores (base 0x01809060, offsets em bytes):
--   0x00  W  FB_ADDR : endereco inicial no framebuffer (17 bits, 0..76799);
--            cada escrita em FB_DATA incrementa o endereco automaticamente
--   0x04  W  FB_DATA : pixel RGB565 (16 LSB); dispara a escrita na SRAM
--   0x08  R  STATUS  : bit0 = busy (escrita ainda nao aceita pelo arbitro)
--   0x00  R  FB_ADDR : leitura de depuracao do endereco atual
--
-- Backpressure: buffer de 1 escrita. Se o NIOS escrever FB_DATA enquanto a
-- escrita anterior ainda nao foi aceita pelo arbitro (fb_ack), waitrequest
-- segura o barramento Avalon. Como o arbitro aceita 1 escrita por pixel de
-- video (a cada 2 ciclos de 50 MHz) e o NIOS II/e leva varios ciclos por
-- IOWR, na pratica o waitrequest quase nunca bloqueia.
--
-- O clock deste componente e o c1 do PLL (50 MHz) - o MESMO clock do
-- arbitro/VGA no top-level, portanto o conduit nao atravessa dominio de
-- clock (sem CDC).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity pixel_writer is
    port (
        clk         : in  std_logic;
        reset_n     : in  std_logic;

        -- Avalon-MM slave
        chipselect  : in  std_logic;
        address     : in  std_logic_vector(1 downto 0);
        write       : in  std_logic;
        writedata   : in  std_logic_vector(31 downto 0);
        read        : in  std_logic;
        readdata    : out std_logic_vector(31 downto 0);
        waitrequest : out std_logic;

        -- conduit para o sram_arbiter (exportado pelo Qsys)
        fb_addr     : out std_logic_vector(16 downto 0);
        fb_data     : out std_logic_vector(15 downto 0);
        fb_we       : out std_logic;
        fb_ack      : in  std_logic
    );
end pixel_writer;

architecture rtl of pixel_writer is

    signal addr_r   : unsigned(16 downto 0)         := (others => '0');
    signal data_r   : std_logic_vector(15 downto 0) := (others => '0');
    signal we_r     : std_logic := '0';

    signal status_w : std_logic_vector(31 downto 0);
    signal addr_w   : std_logic_vector(31 downto 0);

begin

    fb_addr <= std_logic_vector(addr_r);
    fb_data <= data_r;
    fb_we   <= we_r;

    -- segura o NIOS se chegar nova escrita antes da anterior ser aceita
    waitrequest <= '1' when (chipselect = '1' and write = '1' and we_r = '1')
                   else '0';

    status_w(31 downto 1) <= (others => '0');
    status_w(0)           <= we_r;
    addr_w   <= std_logic_vector(resize(addr_r, 32));

    readdata <= status_w when address = "10" else addr_w;

    process (clk)
    begin
        if rising_edge(clk) then
            if reset_n = '0' then
                addr_r <= (others => '0');
                data_r <= (others => '0');
                we_r   <= '0';
            else
                -- arbitro aceitou a escrita: libera o buffer e auto-incrementa
                if we_r = '1' and fb_ack = '1' then
                    we_r   <= '0';
                    addr_r <= addr_r + 1;
                end if;

                -- escrita Avalon (so aceita com o buffer livre; caso
                -- contrario waitrequest esta segurando o master)
                if chipselect = '1' and write = '1' and we_r = '0' then
                    case address is
                        when "00" =>
                            addr_r <= unsigned(writedata(16 downto 0));
                        when "01" =>
                            data_r <= writedata(15 downto 0);
                            we_r   <= '1';
                        when others =>
                            null;
                    end case;
                end if;
            end if;
        end if;
    end process;

end rtl;
