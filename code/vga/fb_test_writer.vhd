-- fb_test_writer.vhd
-- Preenche o framebuffer 320x240 RGB565 com um padrao de teste apos o
-- reset, usando o handshake fb_we/fb_ack do sram_arbiter (a mesma
-- interface que o pixel_writer do NIOS usara na Etapa 3).
--
-- Padrao gerado (escolhido para denunciar erros de enderecamento):
--   R = gradiente horizontal (esquerda escura -> direita clara)
--   G = gradiente vertical   (topo escuro -> base clara)
--   B = xadrez de 32x32 px
-- Qualquer erro no calculo y*320+x ou na escala 2x aparece como
-- cisalhamento/deslocamento visivel do xadrez.
--
-- Taxa: 1 escrita por pixel de video (25 M/s) -> preenche em ~3 ms.
-- Pressionar o reset (KEY0) re-preenche o framebuffer.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity fb_test_writer is
    port (
        clk     : in  std_logic;
        reset_n : in  std_logic;

        -- handshake com o sram_arbiter
        fb_addr : out std_logic_vector(16 downto 0);
        fb_data : out std_logic_vector(15 downto 0);
        fb_we   : out std_logic;
        fb_ack  : in  std_logic;

        done    : out std_logic
    );
end fb_test_writer;

architecture rtl of fb_test_writer is

    signal x      : unsigned(8 downto 0)  := (others => '0');  -- 0..319
    signal y      : unsigned(7 downto 0)  := (others => '0');  -- 0..239
    signal addr_r : unsigned(16 downto 0) := (others => '0');  -- 0..76799
    signal we_r   : std_logic := '1';

    signal checker : std_logic;
    signal blue    : std_logic_vector(4 downto 0);

begin

    checker <= x(5) xor y(5);
    blue    <= (others => checker);

    fb_addr <= std_logic_vector(addr_r);
    fb_data <= std_logic_vector(x(8 downto 4))         -- R: gradiente em x
             & std_logic_vector(y(7 downto 2))         -- G: gradiente em y
             & blue;                                   -- B: xadrez
    fb_we   <= we_r;
    done    <= not we_r;

    process (clk)
    begin
        if rising_edge(clk) then
            if reset_n = '0' then
                x      <= (others => '0');
                y      <= (others => '0');
                addr_r <= (others => '0');
                we_r   <= '1';
            elsif we_r = '1' and fb_ack = '1' then
                -- escrita aceita: avanca para o proximo pixel
                if x = 319 then
                    x <= (others => '0');
                    if y = 239 then
                        we_r <= '0';   -- framebuffer completo
                    else
                        y <= y + 1;
                    end if;
                else
                    x <= x + 1;
                end if;
                addr_r <= addr_r + 1;
            end if;
        end if;
    end process;

end rtl;
