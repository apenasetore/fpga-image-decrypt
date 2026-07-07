--------------------------------------------------------------------------------
-- user_hw_tb.vhd
--
-- Testbench do slave Avalon-MM user_HW (descriptografia XOR).
-- Simula o NIOS II escrevendo chave + dado e lendo o resultado, verificando
-- o protocolo de READY e o vetor de ouro do projeto.
--
-- Como simular (ModelSim-Altera do Quartus 13.0sp1):
--   vlib work
--   vcom user_hw.vhd user_hw_tb.vhd
--   vsim -c work.user_HW_tb -do "run -all; quit"
--
-- (ou GHDL:  ghdl -a user_hw.vhd user_hw_tb.vhd && ghdl -r user_HW_tb)
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity user_HW_tb is
end entity user_HW_tb;

architecture sim of user_HW_tb is

    -- std_logic_vector -> string hex (sem to_hstring, p/ VHDL-93/2002 do ModelSim 10)
    function slv_to_hex(v : std_logic_vector) return string is
        constant n_nibbles : integer := (v'length+3)/4;
        variable result    : string(1 to n_nibbles);
        variable nibble    : std_logic_vector(3 downto 0);
        variable v_padded  : std_logic_vector(n_nibbles*4 - 1 downto 0) := (others => '0');
        variable idx       : integer;
    begin
        v_padded(v'length-1 downto 0) := v;
        for i in 0 to n_nibbles-1 loop
            idx    := n_nibbles - 1 - i;
            nibble := v_padded(idx*4+3 downto idx*4);
            case nibble is
                when "0000" => result(i+1) := '0';
                when "0001" => result(i+1) := '1';
                when "0010" => result(i+1) := '2';
                when "0011" => result(i+1) := '3';
                when "0100" => result(i+1) := '4';
                when "0101" => result(i+1) := '5';
                when "0110" => result(i+1) := '6';
                when "0111" => result(i+1) := '7';
                when "1000" => result(i+1) := '8';
                when "1001" => result(i+1) := '9';
                when "1010" => result(i+1) := 'A';
                when "1011" => result(i+1) := 'B';
                when "1100" => result(i+1) := 'C';
                when "1101" => result(i+1) := 'D';
                when "1110" => result(i+1) := 'E';
                when "1111" => result(i+1) := 'F';
                when others => result(i+1) := 'X';
            end case;
        end loop;
        return result;
    end function;

    constant CLK_PERIOD : time := 20 ns; -- 50 MHz

    signal clk         : std_logic := '0';
    signal reset_n     : std_logic := '0';
    signal address     : std_logic_vector(1 downto 0) := (others => '0');
    signal write_en    : std_logic := '0';
    signal writedata   : std_logic_vector(31 downto 0) := (others => '0');
    signal read_en     : std_logic := '0';
    signal readdata    : std_logic_vector(31 downto 0);
    signal waitrequest : std_logic;

    signal sim_finished : boolean := false;

    procedure avalon_write(
        signal clk_s       : in  std_logic;
        signal address_s   : out std_logic_vector(1 downto 0);
        signal write_s     : out std_logic;
        signal writedata_s : out std_logic_vector(31 downto 0);
        constant addr      : in  std_logic_vector(1 downto 0);
        constant data      : in  std_logic_vector(31 downto 0)
    ) is
    begin
        wait until rising_edge(clk_s);
        address_s   <= addr;
        writedata_s <= data;
        write_s     <= '1';
        wait until rising_edge(clk_s);
        write_s <= '0';
    end procedure;

begin

    DUT: entity work.user_HW
        port map (
            clk                => clk,
            reset_n            => reset_n,
            avs_s0_address     => address,
            avs_s0_write       => write_en,
            avs_s0_writedata   => writedata,
            avs_s0_read        => read_en,
            avs_s0_readdata    => readdata,
            avs_s0_waitrequest => waitrequest
        );

    clk_process: process
    begin
        while not sim_finished loop
            clk <= '0';
            wait for CLK_PERIOD/2;
            clk <= '1';
            wait for CLK_PERIOD/2;
        end loop;
        wait;
    end process;

    stim_process: process
        constant ADDR_DATA_IN     : std_logic_vector(1 downto 0) := "00";
        constant ADDR_KEY_IN      : std_logic_vector(1 downto 0) := "01";
        constant ADDR_DATA_OUT    : std_logic_vector(1 downto 0) := "10";
        constant ADDR_STATUS_CTRL : std_logic_vector(1 downto 0) := "11";

        -- Vetor de ouro do projeto: DEADBEEF xor 12345678 = CC99E897
        variable v_key      : std_logic_vector(31 downto 0) := x"DEADBEEF";
        variable v_data     : std_logic_vector(31 downto 0) := x"12345678";
        variable v_expected : std_logic_vector(31 downto 0);
    begin
        reset_n <= '0';
        wait for CLK_PERIOD * 3;
        reset_n <= '1';
        wait until rising_edge(clk);

        ------------------------------------------------------------------
        -- Caso 1: chave + dado, espera READY e le resultado (vetor de ouro)
        ------------------------------------------------------------------
        avalon_write(clk, address, write_en, writedata, ADDR_KEY_IN, v_key);
        avalon_write(clk, address, write_en, writedata, ADDR_DATA_IN, v_data);

        wait until rising_edge(clk);
        wait until rising_edge(clk);

        address <= ADDR_STATUS_CTRL;
        read_en <= '1';
        wait until rising_edge(clk);
        read_en <= '0';
        assert readdata(0) = '1'
            report "ERRO: READY deveria estar em 1 apos escrita em DATA_IN"
            severity error;

        wait until rising_edge(clk);
        address <= ADDR_DATA_OUT;
        read_en <= '1';
        wait until rising_edge(clk);
        read_en <= '0';

        v_expected := v_data xor v_key;
        assert readdata = v_expected
            report "ERRO: DATA_OUT incorreto! Esperado XOR(data, key)."
            severity error;
        assert readdata = x"CC99E897"
            report "ERRO: vetor de ouro falhou (esperado 0xCC99E897)."
            severity error;
        if readdata = v_expected then
            report "Caso 1 OK: DATA_OUT = 0x" & slv_to_hex(readdata);
        end if;

        wait until rising_edge(clk);
        address <= ADDR_STATUS_CTRL;
        read_en <= '1';
        wait until rising_edge(clk);
        read_en <= '0';
        assert readdata(0) = '0'
            report "ERRO: READY deveria cair para 0 apos leitura de DATA_OUT"
            severity error;

        ------------------------------------------------------------------
        -- Caso 2: nova palavra com a mesma chave (fluxo continuo de pixels)
        ------------------------------------------------------------------
        v_data := x"DEADBEEF";
        avalon_write(clk, address, write_en, writedata, ADDR_DATA_IN, v_data);
        wait until rising_edge(clk);
        wait until rising_edge(clk);

        address <= ADDR_DATA_OUT;
        read_en <= '1';
        wait until rising_edge(clk);
        read_en <= '0';

        v_expected := v_data xor v_key;
        assert readdata = v_expected
            report "ERRO: Caso 2 - DATA_OUT incorreto com chave reaproveitada."
            severity error;
        if readdata = v_expected then
            report "Caso 2 OK: chave reaproveitada, XOR correto.";
        end if;

        report "Testbench concluido.";
        sim_finished <= true;
        wait;
    end process;

end architecture sim;
