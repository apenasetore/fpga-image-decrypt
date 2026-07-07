-- vga_controller.vhd
-- Controlador VGA 640x480 @ 60 Hz para a placa DE2 (DAC ADV7123).
--
-- Roda inteiramente a 50 MHz usando um clock-enable de 25 MHz (pix_half):
-- cada pixel dura 2 ciclos de 50 MHz. Isso evita um segundo dominio de
-- clock e ja prepara os "slots" de tempo usados pelo arbitro da SRAM
-- (Etapa 2): metade do periodo do pixel para leitura do framebuffer,
-- metade para escrita da CPU.
--
-- Timing 640x480@60 (pixel clock 25 MHz; nominal 25.175 - monitores aceitam):
--   Horizontal: 640 visiveis + 16 front porch + 96 sync + 48 back porch = 800
--   Vertical:   480 visiveis + 10 front porch +  2 sync + 33 back porch = 525
--   HS e VS sao ATIVOS EM NIVEL BAIXO neste modo.
--
-- Convencao dos pinos da DE2 (nomes do .qsf):
--   VGA_BLANK e o BLANK_N do ADV7123 (ativo-baixo): '1' = area visivel.
--   VGA_SYNC  e o SYNC_N (sync-on-green): mantido em '0' (desabilitado).
--   VGA_CLK alimenta o ADV7123, que amostra RGB/BLANK na borda de subida;
--   como VGA_CLK = pix_half troca 20 ns depois dos dados, ha folga de
--   setup/hold de ~20 ns para os 25 MHz.
--
-- Interface de pixel (para a Etapa 2 - framebuffer na SRAM):
--   fetch_x/fetch_y: coordenadas 320x240 do PROXIMO pixel a ser exibido
--   (escala 2x: cada pixel do framebuffer vira um bloco 2x2 na tela).
--   O dado correspondente deve estar em pixel_in (RGB565) na borda de
--   subida de clk50 em que pix_half='1' (fim do periodo do pixel).
--   Com pattern_sel='1' o pixel_in e ignorado e barras de cores internas
--   sao exibidas (teste da Etapa 1).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vga_controller is
    port (
        clk50       : in  std_logic;
        reset_n     : in  std_logic;

        -- entrada de pixel (RGB565) e seletor de padrao de teste
        pixel_in    : in  std_logic_vector(15 downto 0);
        pattern_sel : in  std_logic;

        -- exportados para o arbitro da SRAM (Etapa 2)
        pix_half    : out std_logic;                     -- '0'=1a metade (slot leitura), '1'=2a metade (slot escrita)
        fetch_x     : out std_logic_vector(8 downto 0);  -- 0..319, coluna do proximo pixel no framebuffer
        fetch_y     : out std_logic_vector(7 downto 0);  -- 0..239, linha do proximo pixel no framebuffer
        fetch_en    : out std_logic;                     -- '1' se o proximo pixel e da area visivel

        -- pinos VGA (nomes casam com o .qsf)
        VGA_R       : out std_logic_vector(9 downto 0);
        VGA_G       : out std_logic_vector(9 downto 0);
        VGA_B       : out std_logic_vector(9 downto 0);
        VGA_CLK     : out std_logic;
        VGA_HS      : out std_logic;
        VGA_VS      : out std_logic;
        VGA_BLANK   : out std_logic;
        VGA_SYNC    : out std_logic
    );
end vga_controller;

architecture rtl of vga_controller is

    -- timing 640x480@60
    constant H_VIS   : integer := 640;
    constant H_FP    : integer := 16;
    constant H_SYNC  : integer := 96;
    constant H_TOTAL : integer := 800;   -- 640+16+96+48

    constant V_VIS   : integer := 480;
    constant V_FP    : integer := 10;
    constant V_SYNC  : integer := 2;
    constant V_TOTAL : integer := 525;   -- 480+10+2+33

    signal pix_half_r : std_logic := '0';
    signal hcount     : unsigned(9 downto 0) := (others => '0');
    signal vcount     : unsigned(9 downto 0) := (others => '0');

    -- proximo pixel (lookahead combinacional para a pre-busca de 1 pixel)
    signal h_next     : unsigned(9 downto 0);
    signal v_next     : unsigned(9 downto 0);

    -- registradores de saida (trocam juntos na fronteira do pixel)
    signal hs_r       : std_logic := '1';
    signal vs_r       : std_logic := '1';
    signal active_r   : std_logic := '0';
    signal r_out      : std_logic_vector(9 downto 0) := (others => '0');
    signal g_out      : std_logic_vector(9 downto 0) := (others => '0');
    signal b_out      : std_logic_vector(9 downto 0) := (others => '0');

begin

    -- lookahead: coordenadas do pixel seguinte ao atual
    h_next <= (others => '0') when hcount = H_TOTAL - 1 else hcount + 1;
    v_next <= vcount                when hcount /= H_TOTAL - 1 else
              (others => '0')       when vcount = V_TOTAL - 1  else
              vcount + 1;

    -- coordenadas do framebuffer 320x240 (escala 2x = shift right 1)
    fetch_x  <= std_logic_vector(h_next(9 downto 1));
    fetch_y  <= std_logic_vector(v_next(8 downto 1));
    fetch_en <= '1' when (h_next < H_VIS and v_next < V_VIS) else '0';

    process (clk50)
        variable active_next : std_logic;
        variable bar         : std_logic_vector(2 downto 0);
        variable r_on, g_on, b_on : std_logic;
    begin
        if rising_edge(clk50) then
            if reset_n = '0' then
                pix_half_r <= '0';
                hcount     <= (others => '0');
                vcount     <= (others => '0');
                hs_r       <= '1';
                vs_r       <= '1';
                active_r   <= '0';
                r_out      <= (others => '0');
                g_out      <= (others => '0');
                b_out      <= (others => '0');
            else
                pix_half_r <= not pix_half_r;

                -- fim do periodo do pixel: avanca para h_next/v_next e
                -- registra todas as saidas de uma vez (sem skew entre
                -- sync e dados)
                if pix_half_r = '1' then
                    hcount <= h_next;
                    vcount <= v_next;

                    -- HS/VS ativos-baixo
                    if h_next >= H_VIS + H_FP and h_next < H_VIS + H_FP + H_SYNC then
                        hs_r <= '0';
                    else
                        hs_r <= '1';
                    end if;
                    if v_next >= V_VIS + V_FP and v_next < V_VIS + V_FP + V_SYNC then
                        vs_r <= '0';
                    else
                        vs_r <= '1';
                    end if;

                    if h_next < H_VIS and v_next < V_VIS then
                        active_next := '1';
                    else
                        active_next := '0';
                    end if;
                    active_r <= active_next;

                    if active_next = '0' then
                        r_out <= (others => '0');
                        g_out <= (others => '0');
                        b_out <= (others => '0');
                    elsif pattern_sel = '1' then
                        -- 8 barras de 64px: branco, amarelo, ciano, verde,
                        -- magenta, vermelho, azul, preto
                        bar  := std_logic_vector(h_next(8 downto 6));
                        r_on := not bar(1);
                        g_on := not bar(2);
                        b_on := not bar(0);
                        r_out <= (others => r_on);
                        g_out <= (others => g_on);
                        b_out <= (others => b_on);
                    else
                        -- expansao RGB565 -> 10 bits do DAC
                        r_out <= pixel_in(15 downto 11) & "00000";
                        g_out <= pixel_in(10 downto 5)  & "0000";
                        b_out <= pixel_in(4 downto 0)   & "00000";
                    end if;
                end if;
            end if;
        end if;
    end process;

    pix_half  <= pix_half_r;

    VGA_CLK   <= pix_half_r;
    VGA_HS    <= hs_r;
    VGA_VS    <= vs_r;
    VGA_BLANK <= active_r;   -- BLANK_N: '1' = visivel
    VGA_SYNC  <= '0';        -- SYNC_N: sem sync-on-green
    VGA_R     <= r_out;
    VGA_G     <= g_out;
    VGA_B     <= b_out;

end rtl;
