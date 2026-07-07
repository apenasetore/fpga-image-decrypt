--------------------------------------------------------------------------------
-- user_hw.vhd
--
-- Projeto Final - Logica Reconfiguravel - Placa DE2 (Cyclone II)
--
-- Slave Avalon-MM de 32 bits responsavel pela descriptografia XOR de imagens.
-- O NIOS II escreve, palavra a palavra (32 bits = 2 pixels RGB565), o dado
-- criptografado e a chave correspondente; o hardware calcula o XOR de forma
-- combinacional e disponibiliza o resultado em um registrador de saida,
-- sinalizando "pronto" atraves do registrador de status.
--
-- Mapa de registradores (avs_s0_address = endereco de PALAVRA, 2 bits):
--
--   0x0 (byte 0x00)  DATA_IN     (W)  - palavra criptografada de entrada
--   0x1 (byte 0x04)  KEY_IN      (W)  - palavra da chave de entrada
--   0x2 (byte 0x08)  DATA_OUT    (R)  - DATA_IN xor KEY_IN (registrado)
--   0x3 (byte 0x0C)  STATUS_CTRL (R)  - bit0 = READY
--
-- Funcionamento:
--   1) NIOS escreve KEY_IN  (uma vez por imagem)
--   2) NIOS escreve DATA_IN -> dispara o calculo do XOR
--   3) Hardware registra data_in xor key_in em data_out apos 1 ciclo e
--      levanta o bit READY
--   4) NIOS le DATA_OUT -> READY baixa automaticamente
--
-- O XOR resolve em 1 ciclo; como cada IOWR/IORD do NIOS leva varios ciclos,
-- na pratica o resultado ja esta pronto quando o NIOS for ler (nao e preciso
-- ficar lendo o STATUS). O flag READY existe para deixar a interface no estilo
-- "pipeline", caso o algoritmo seja trocado por outro mais lento no futuro.
--
-- Nota de integracao: a interface (portas avs_s0_*, address de 2 bits, sem
-- chipselect) e casada pelo user_hw_hw.tcl. Base 0x1809000 (travada no Qsys).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity user_HW is
    port (
        -- Clock e reset do sistema Avalon (Qsys)
        clk        : in  std_logic;
        reset_n    : in  std_logic;

        -- Interface Avalon-MM Slave (4 registradores -> 2 bits de endereco)
        avs_s0_address     : in  std_logic_vector(1 downto 0);
        avs_s0_write       : in  std_logic;
        avs_s0_writedata   : in  std_logic_vector(31 downto 0);
        avs_s0_read        : in  std_logic;
        avs_s0_readdata    : out std_logic_vector(31 downto 0);
        avs_s0_waitrequest : out std_logic
    );
end entity user_HW;

architecture rtl of user_HW is

    -- Offsets do mapa de registradores
    constant ADDR_DATA_IN     : std_logic_vector(1 downto 0) := "00";
    constant ADDR_KEY_IN      : std_logic_vector(1 downto 0) := "01";
    constant ADDR_DATA_OUT    : std_logic_vector(1 downto 0) := "10";
    constant ADDR_STATUS_CTRL : std_logic_vector(1 downto 0) := "11";

    -- Registradores internos
    signal reg_data_in  : std_logic_vector(31 downto 0) := (others => '0');
    signal reg_key_in   : std_logic_vector(31 downto 0) := (others => '0');
    signal reg_data_out : std_logic_vector(31 downto 0) := (others => '0');
    signal reg_ready    : std_logic := '0';

    -- Pulso interno: nova palavra criptografada escrita -> dispara o XOR
    signal start_calc   : std_logic := '0';

begin

    -- Slave de zero wait-state: toda operacao conclui em 1 ciclo
    avs_s0_waitrequest <= '0';

    ----------------------------------------------------------------------
    -- Escrita: captura DATA_IN e KEY_IN vindos do NIOS
    ----------------------------------------------------------------------
    process (clk, reset_n)
    begin
        if reset_n = '0' then
            reg_data_in <= (others => '0');
            reg_key_in  <= (others => '0');
            start_calc  <= '0';

        elsif rising_edge(clk) then

            start_calc <= '0';  -- pulso de 1 ciclo por padrao

            if avs_s0_write = '1' then
                case avs_s0_address is

                    when ADDR_KEY_IN =>
                        reg_key_in <= avs_s0_writedata;

                    when ADDR_DATA_IN =>
                        reg_data_in <= avs_s0_writedata;
                        start_calc  <= '1';

                    when others =>
                        -- DATA_OUT/STATUS sao somente leitura
                        null;

                end case;
            end if;

        end if;
    end process;

    ----------------------------------------------------------------------
    -- Nucleo XOR: registra data_in xor key_in quando start_calc = '1'
    -- e controla o flag READY (sobe no calculo, desce na leitura de DATA_OUT)
    ----------------------------------------------------------------------
    process (clk, reset_n)
    begin
        if reset_n = '0' then
            reg_data_out <= (others => '0');
            reg_ready    <= '0';

        elsif rising_edge(clk) then

            if start_calc = '1' then
                reg_data_out <= reg_data_in xor reg_key_in;
                reg_ready    <= '1';
            elsif (avs_s0_read = '1' and avs_s0_address = ADDR_DATA_OUT) then
                reg_ready <= '0';
            end if;

        end if;
    end process;

    ----------------------------------------------------------------------
    -- Leitura: multiplexa o registrador requisitado para o barramento
    ----------------------------------------------------------------------
    process (avs_s0_address, reg_data_out, reg_ready)
    begin
        case avs_s0_address is

            when ADDR_DATA_OUT =>
                avs_s0_readdata <= reg_data_out;

            when ADDR_STATUS_CTRL =>
                avs_s0_readdata <= (31 downto 1 => '0') & reg_ready;

            when others =>
                avs_s0_readdata <= (others => '0');

        end case;
    end process;

end architecture rtl;
