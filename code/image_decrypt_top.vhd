-- image_decrypt_top
-- Brent Erickson
-- Top level system file

library ieee;

use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.vital_primitives.all;
use work.DE2_CONSTANTS.all;

entity image_decrypt_top is
        port (
		-- Reset and Clock
		KEY		: in std_logic_vector (0 downto 0);
		CLOCK_50	: in std_logic;
		CLOCK_27 : in std_logic;

		-- SDRAM On Board
		DRAM_ADDR	: out DE2_SDRAM_ADDR_BUS;
		DRAM_BA_0	: out std_logic;
		DRAM_BA_1	: out std_logic;
		DRAM_CAS_N	: out std_logic;
		DRAM_CKE	: out std_logic;
		DRAM_CLK	: out std_logic;
		DRAM_CS_N	: out std_logic;
		DRAM_DQ		: inout DE2_SDRAM_DATA_BUS;
		DRAM_LDQM	: out std_logic;
		DRAM_UDQM	: out std_logic;
		DRAM_RAS_N	: out std_logic;
		DRAM_WE_N	: out std_logic;
		
		-- Ethernet
		ENET_CLK		:	out std_logic;
		ENET_CMD		:	out std_logic;
		ENET_CS_N	:	out std_logic;
		ENET_INT		:	in std_logic;
		ENET_RD_N	: 	out std_logic;
		ENET_WR_N	:	out std_logic;
		ENET_RST_N	:	out std_logic;
		ENET_DATA	: 	inout std_logic_vector(15 downto 0);
		
		-- Flash memory
		FL_ADDR 		:	out std_logic_vector (21 downto 0);
		FL_CE_N 		:	out std_logic_vector (0 downto 0);
		FL_OE_N 		:	out std_logic_vector (0 downto 0);
		FL_DQ 		:	inout std_logic_vector (7 downto 0);
		FL_RST_N 	:	out std_logic_vector (0 downto 0);
		FL_WE_N 		:	out std_logic_vector (0 downto 0);

		-- VGA (DAC ADV7123)
		VGA_R		:	out std_logic_vector (9 downto 0);
		VGA_G		:	out std_logic_vector (9 downto 0);
		VGA_B		:	out std_logic_vector (9 downto 0);
		VGA_CLK		:	out std_logic;
		VGA_HS		:	out std_logic;
		VGA_VS		:	out std_logic;
		VGA_BLANK	:	out std_logic;
		VGA_SYNC	:	out std_logic;

		-- SRAM 512KB (framebuffer 320x240 RGB565)
		SRAM_ADDR	:	out DE2_SRAM_ADDR_BUS;
		SRAM_DQ		:	inout DE2_SRAM_DATA_BUS;
		SRAM_CE_N	:	out std_logic;
		SRAM_OE_N	:	out std_logic;
		SRAM_WE_N	:	out std_logic;
		SRAM_UB_N	:	out std_logic;
		SRAM_LB_N	:	out std_logic;

		-- debug do VGA: SW0 em cima = barras de cores; LEDG = prova de vida
		SW			:	in std_logic_vector (0 downto 0);
		LEDG		:	out std_logic_vector (2 downto 0)
	);
end image_decrypt_top;


architecture structure of image_decrypt_top is

	component nios_system is
	port (
	         clk_clk                                 : in    std_logic                     := 'X';             -- clk
            reset_reset_n                           : in    std_logic                     := 'X';             -- reset_n             -- export

            altpll_0_c0_clk                         : out   std_logic;                                        -- clk
            altpll_0_c1_clk                         : out   std_logic;                                        -- clk (50 MHz, dominio do sistema)

            pixel_writer_0_fb_addr                  : out   std_logic_vector(16 downto 0);                    -- addr
            pixel_writer_0_fb_data                  : out   std_logic_vector(15 downto 0);                    -- data
            pixel_writer_0_fb_we                    : out   std_logic;                                        -- we
            pixel_writer_0_fb_ack                   : in    std_logic                     := 'X';             -- ack

				sdram_0_wire_addr                       : out   std_logic_vector(11 downto 0);                    -- addr
            sdram_0_wire_ba                         : out   std_logic_vector(1 downto 0);                     -- ba
            sdram_0_wire_cas_n                      : out   std_logic;                                        -- cas_n
            sdram_0_wire_cke                        : out   std_logic;                                        -- cke
            sdram_0_wire_cs_n                       : out   std_logic;                                        -- cs_n
            sdram_0_wire_dq                         : inout std_logic_vector(15 downto 0) := (others => 'X'); -- dq
            sdram_0_wire_dqm                        : out   std_logic_vector(1 downto 0);                     -- dqm
            sdram_0_wire_ras_n                      : out   std_logic;                                        -- ras_n
            sdram_0_wire_we_n                       : out   std_logic;                                        -- we_n
            
            dm9000a_if_0_s1_export_DATA             : inout std_logic_vector(15 downto 0) := (others => 'X'); -- DATA
            dm9000a_if_0_s1_export_CMD              : out   std_logic;                                        -- CMD
            dm9000a_if_0_s1_export_RD_N             : out   std_logic;                                        -- RD_N
            dm9000a_if_0_s1_export_WR_N             : out   std_logic;                                        -- WR_N
            dm9000a_if_0_s1_export_CS_N             : out   std_logic;                                        -- CS_N
            dm9000a_if_0_s1_export_RST_N            : out   std_logic;                                        -- RST_N
            dm9000a_if_0_s1_export_INT              : in    std_logic                     := 'X';             -- INT
            dm9000a_if_0_s1_export_CLK              : out   std_logic;    
				
				tristate_conduit_bridge_0_out_generic_tristate_controller_0_tcm_read_n_out       : out   std_logic_vector(0 downto 0);                     -- generic_tristate_controller_0_tcm_read_n_out
            tristate_conduit_bridge_0_out_generic_tristate_controller_0_tcm_data_out         : inout std_logic_vector(7 downto 0)  := (others => 'X'); -- generic_tristate_controller_0_tcm_data_out
            tristate_conduit_bridge_0_out_generic_tristate_controller_0_tcm_chipselect_n_out : out   std_logic_vector(0 downto 0);                     -- generic_tristate_controller_0_tcm_chipselect_n_out
            tristate_conduit_bridge_0_out_generic_tristate_controller_0_tcm_write_n_out      : out   std_logic_vector(0 downto 0);                     -- generic_tristate_controller_0_tcm_write_n_out
            tristate_conduit_bridge_0_out_generic_tristate_controller_0_tcm_address_out      : out   std_logic_vector(21 downto 0)                     -- generic_tristate_controller_0_tcm_address_out
				
			 );
    end component nios_system;

	component vga_controller is
	port (
            clk50       : in  std_logic;
            reset_n     : in  std_logic;
            pixel_in    : in  std_logic_vector(15 downto 0);
            pattern_sel : in  std_logic;
            pix_half    : out std_logic;
            fetch_x     : out std_logic_vector(8 downto 0);
            fetch_y     : out std_logic_vector(7 downto 0);
            fetch_en    : out std_logic;
            VGA_R       : out std_logic_vector(9 downto 0);
            VGA_G       : out std_logic_vector(9 downto 0);
            VGA_B       : out std_logic_vector(9 downto 0);
            VGA_CLK     : out std_logic;
            VGA_HS      : out std_logic;
            VGA_VS      : out std_logic;
            VGA_BLANK   : out std_logic;
            VGA_SYNC    : out std_logic
		 );
	end component vga_controller;

	component sram_arbiter is
	port (
            clk50     : in  std_logic;
            reset_n   : in  std_logic;
            pix_half  : in  std_logic;
            fetch_x   : in  std_logic_vector(8 downto 0);
            fetch_y   : in  std_logic_vector(7 downto 0);
            pixel_out : out std_logic_vector(15 downto 0);
            fb_addr   : in  std_logic_vector(16 downto 0);
            fb_data   : in  std_logic_vector(15 downto 0);
            fb_we     : in  std_logic;
            fb_ack    : out std_logic;
            SRAM_ADDR : out std_logic_vector(17 downto 0);
            SRAM_DQ   : inout std_logic_vector(15 downto 0);
            SRAM_CE_N : out std_logic;
            SRAM_OE_N : out std_logic;
            SRAM_WE_N : out std_logic;
            SRAM_UB_N : out std_logic;
            SRAM_LB_N : out std_logic
		 );
	end component sram_arbiter;

	component fb_test_writer is
	port (
            clk     : in  std_logic;
            reset_n : in  std_logic;
            fb_addr : out std_logic_vector(16 downto 0);
            fb_data : out std_logic_vector(15 downto 0);
            fb_we   : out std_logic;
            fb_ack  : in  std_logic;
            done    : out std_logic
		 );
	end component fb_test_writer;

	-- signals to match provided IP core to specific SDRAM chip of our system
	signal BA	: std_logic_vector (1 downto 0);
	signal DQM	: std_logic_vector (1 downto 0);

	-- pixel vindo do framebuffer na SRAM (via sram_arbiter)
	signal fb_pixel		: std_logic_vector (15 downto 0);
	signal pattern_sel_s	: std_logic;

	-- ligacao vga_controller <-> sram_arbiter
	signal pix_half_s	: std_logic;
	signal fetch_x_s	: std_logic_vector (8 downto 0);
	signal fetch_y_s	: std_logic_vector (7 downto 0);

	-- clock do sistema exportado do PLL (c1, 50 MHz): mesmo dominio do
	-- Avalon, usado por todo o caminho de video
	signal clk_sys		: std_logic;

	-- porta de escrita do framebuffer: fb_test_writer preenche o padrao
	-- no boot e, ao terminar (tw_done), cede a porta ao pixel_writer
	signal tw_addr		: std_logic_vector (16 downto 0);
	signal tw_data		: std_logic_vector (15 downto 0);
	signal tw_we		: std_logic;
	signal tw_ack		: std_logic;
	signal tw_done		: std_logic;

	signal pw_addr		: std_logic_vector (16 downto 0);
	signal pw_data		: std_logic_vector (15 downto 0);
	signal pw_we		: std_logic;
	signal pw_ack		: std_logic;

	signal fbw_addr		: std_logic_vector (16 downto 0);
	signal fbw_data		: std_logic_vector (15 downto 0);
	signal fbw_we		: std_logic;
	signal fbw_ack		: std_logic;

	-- sinais internos espelhando HS/VS (porta out nao pode ser lida)
	signal vga_hs_int	: std_logic;
	signal vga_vs_int	: std_logic;

	-- contadores de debug: heartbeat do clock e atividade de HS/VS
	signal hb_cnt	: unsigned (25 downto 0) := (others => '0');
	signal hs_cnt	: unsigned (15 downto 0) := (others => '0');
	signal vs_cnt	: unsigned (7 downto 0)  := (others => '0');
	signal hs_prev	: std_logic := '1';
	signal vs_prev	: std_logic := '1';
begin

	-- SW0 embaixo ('0') = framebuffer da SRAM; SW0 em cima ('1') = barras
	-- de cores internas (debug do caminho VGA, independente da SRAM)
	pattern_sel_s <= SW(0);

	DRAM_BA_1 <= BA(1);
	DRAM_BA_0 <= BA(0);

	DRAM_UDQM <= DQM(1);
	DRAM_LDQM <= DQM(0);
	FL_RST_N <= "1";
	
    u0 : component nios_system
        port map (
            reset_reset_n                           => KEY(0),             -- reset.reset_n

            altpll_0_c0_clk                         => DRAM_CLK, 		      --altpll_0_c0.clk
            altpll_0_c1_clk                         => clk_sys,            --altpll_0_c1.clk

            pixel_writer_0_fb_addr                  => pw_addr,            --pixel_writer_0_fb.addr
            pixel_writer_0_fb_data                  => pw_data,            --.data
            pixel_writer_0_fb_we                    => pw_we,              --.we
            pixel_writer_0_fb_ack                   => pw_ack,             --.ack

				sdram_0_wire_addr                       => DRAM_ADDR, 		 	--sdram_0_wire.addr
            sdram_0_wire_ba                         => BA,                 --.ba
            sdram_0_wire_cas_n                      => DRAM_CAS_N,			--.cas_n
            sdram_0_wire_cke                        => DRAM_CKE,			   --.cke
            sdram_0_wire_cs_n                       => DRAM_CS_N,          --.cs_n
            sdram_0_wire_dq                         => DRAM_DQ,  			   --.dq
            sdram_0_wire_dqm                        => DQM,   				   --.dqm
            sdram_0_wire_ras_n                      => DRAM_RAS_N,			--.ras_n
            sdram_0_wire_we_n                       => DRAM_WE_N, 			--.we_n

            clk_clk                                 => CLOCK_50,           --clk.clk
				
            dm9000a_if_0_s1_export_DATA             => ENET_DATA,          --dm9000a_if_0_s1_export.DATA
            dm9000a_if_0_s1_export_CMD              => ENET_CMD,           --.CMD
            dm9000a_if_0_s1_export_RD_N             => ENET_RD_N,          --.RD_N
            dm9000a_if_0_s1_export_WR_N             => ENET_WR_N,          --.WR_N
            dm9000a_if_0_s1_export_CS_N             => ENET_CS_N,          --.CS_N
            dm9000a_if_0_s1_export_RST_N            => ENET_RST_N,         --.RST_N
            dm9000a_if_0_s1_export_INT              => ENET_INT,           --.INT
            dm9000a_if_0_s1_export_CLK              => ENET_CLK,           --.CLK
				
				tristate_conduit_bridge_0_out_generic_tristate_controller_0_tcm_read_n_out       => FL_OE_N,    -- tristate_conduit_bridge_0_out.generic_tristate_controller_0_tcm_read_n_out
            tristate_conduit_bridge_0_out_generic_tristate_controller_0_tcm_data_out         => FL_DQ,      --.generic_tristate_controller_0_tcm_data_out
            tristate_conduit_bridge_0_out_generic_tristate_controller_0_tcm_chipselect_n_out => FL_CE_N, 	--.generic_tristate_controller_0_tcm_chipselect_n_out
            tristate_conduit_bridge_0_out_generic_tristate_controller_0_tcm_write_n_out      => FL_WE_N,    --.generic_tristate_controller_0_tcm_write_n_out
            tristate_conduit_bridge_0_out_generic_tristate_controller_0_tcm_address_out      => FL_ADDR     -- .generic_tristate_controller_0_tcm_address_out

		);

	-- mux da porta de escrita do framebuffer: durante o preenchimento do
	-- padrao de boot o fb_test_writer e o dono; depois (tw_done='1') o
	-- pixel_writer do NIOS assume
	fbw_addr <= tw_addr when tw_done = '0' else pw_addr;
	fbw_data <= tw_data when tw_done = '0' else pw_data;
	fbw_we   <= tw_we   when tw_done = '0' else pw_we;
	tw_ack   <= fbw_ack when tw_done = '0' else '0';
	pw_ack   <= fbw_ack when tw_done = '1' else '0';

	-- VGA lendo o framebuffer da SRAM (ou barras internas com SW0 em cima)
	vga0 : component vga_controller
		port map (
			clk50       => clk_sys,
			reset_n     => KEY(0),
			pixel_in    => fb_pixel,
			pattern_sel => pattern_sel_s,
			pix_half    => pix_half_s,
			fetch_x     => fetch_x_s,
			fetch_y     => fetch_y_s,
			fetch_en    => open,
			VGA_R       => VGA_R,
			VGA_G       => VGA_G,
			VGA_B       => VGA_B,
			VGA_CLK     => VGA_CLK,
			VGA_HS      => vga_hs_int,
			VGA_VS      => vga_vs_int,
			VGA_BLANK   => VGA_BLANK,
			VGA_SYNC    => VGA_SYNC
		);

	VGA_HS <= vga_hs_int;
	VGA_VS <= vga_vs_int;

	-- arbitro da SRAM: slot de escrita na 1a metade do pixel, leitura na 2a
	arb0 : component sram_arbiter
		port map (
			clk50     => clk_sys,
			reset_n   => KEY(0),
			pix_half  => pix_half_s,
			fetch_x   => fetch_x_s,
			fetch_y   => fetch_y_s,
			pixel_out => fb_pixel,
			fb_addr   => fbw_addr,
			fb_data   => fbw_data,
			fb_we     => fbw_we,
			fb_ack    => fbw_ack,
			SRAM_ADDR => SRAM_ADDR,
			SRAM_DQ   => SRAM_DQ,
			SRAM_CE_N => SRAM_CE_N,
			SRAM_OE_N => SRAM_OE_N,
			SRAM_WE_N => SRAM_WE_N,
			SRAM_UB_N => SRAM_UB_N,
			SRAM_LB_N => SRAM_LB_N
		);

	-- preenche o framebuffer com padrao de teste apos o reset (KEY0)
	tw0 : component fb_test_writer
		port map (
			clk     => clk_sys,
			reset_n => KEY(0),
			fb_addr => tw_addr,
			fb_data => tw_data,
			fb_we   => tw_we,
			fb_ack  => tw_ack,
			done    => tw_done
		);

	-- LEDs de prova de vida do caminho VGA:
	--   LEDG0 pisca ~0.7 Hz: FPGA configurado e CLOCK_50 vivo
	--   LEDG1 pisca ~1.9 Hz: VSYNC ocorrendo (quadros de 60 Hz sendo gerados)
	--   LEDG2 pisca ~1.9 Hz: HSYNC ocorrendo (linhas de 31.5 kHz sendo geradas)
	process (clk_sys)
	begin
		if rising_edge(clk_sys) then
			hb_cnt  <= hb_cnt + 1;
			hs_prev <= vga_hs_int;
			vs_prev <= vga_vs_int;
			if hs_prev = '1' and vga_hs_int = '0' then
				hs_cnt <= hs_cnt + 1;
			end if;
			if vs_prev = '1' and vga_vs_int = '0' then
				vs_cnt <= vs_cnt + 1;
			end if;
		end if;
	end process;

	LEDG(0) <= hb_cnt(25);
	LEDG(1) <= vs_cnt(4);
	LEDG(2) <= hs_cnt(13);

end structure;

library ieee;

--DE2 Constants

use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.vital_primitives.all;

package DE2_CONSTANTS is
	subtype DE2_LCD_DATA_BUS	is std_logic_vector(7 downto 0);
	
	subtype DE2_LED_GREEN	is std_logic_vector(7 downto 0);

	subtype DE2_SRAM_ADDR_BUS	is std_logic_vector(17 downto 0);
	subtype DE2_SRAM_DATA_BUS	is std_logic_vector(15 downto 0);

	subtype DE2_SDRAM_ADDR_BUS	is std_logic_vector(11 downto 0);
	subtype DE2_SDRAM_DATA_BUS is std_logic_vector(15 downto 0);

end DE2_CONSTANTS;

