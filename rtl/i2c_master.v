`timescale 1ns / 1ps
//==============================================================================
// Модуль  : i2c_master (верхній рівень)
// Опис    : I2C Master, запис або читання одного байта
//   запис  : START -> ADDR+W -> ACK -> DATA (Tx) -> ACK  -> STOP
//   читання: START -> ADDR+R -> ACK -> DATA (Rx) -> NACK -> STOP
// Мова    : Verilog-2001
// Частоти : CLK_FREQ = 50 МГц, I2C_FREQ = 100 кГц (Standard-mode)
//
// Один біт I2C ділиться на 4 фази; строб tick надходить кожні
// TICK_DIV = CLK_FREQ / (I2C_FREQ * 4) = 125 тактів clk (2,5 мкс):
//   фаза 0 : SCL = 0, зміна SDA
//   фаза 1 : SCL піднімається
//   фаза 2 : SCL = 1, читання SDA (біт даних або ACK)
//   фаза 3 : SCL опускається, перехід до наступного біта / стану
//==============================================================================
module i2c_master #(
    parameter CLK_FREQ = 50_000_000,  // системна частота, Гц
    parameter I2C_FREQ = 100_000      // частота шини SCL, Гц
)(
    input  wire       clk,        // системний такт 50 МГц
    input  wire       rst,        // синхронне скидання, активний рівень '1'
    input  wire       start,      // імпульс запуску (приймається в стані IDLE)
    input  wire       rw,         // напрям: 0 - запис, 1 - читання
    input  wire [6:0] addr,       // 7-бітна адреса Slave
    input  wire [7:0] data_in,    // байт для передачі (запис)
    output reg  [7:0] data_out,   // прийнятий байт (читання)
    output reg        rd_valid,   // імпульс 1 такт: data_out оновлено
    output reg        busy,       // '1' - триває обмін
    output reg        ack_error,  // '1' - Slave не підтвердив адресу або дані
    output reg        scl,        // лінія тактування I2C
    inout  wire       sda         // лінія даних I2C (відкритий стік)
);
    //--------------------------------------------------------------------------
    // Константи та коди станів
    //--------------------------------------------------------------------------
    localparam integer TICK_DIV = CLK_FREQ / (I2C_FREQ * 4);   // = 125

    localparam [3:0] S_IDLE     = 4'd0,  // спокій: SCL = 1, SDA = 1
                     S_START    = 4'd1,  // умова START
                     S_ADDR     = 4'd2,  // передача 7 біт адреси та біта R/W
                     S_ACK_ADDR = 4'd3,  // підтвердження адреси від Slave
                     S_WR_DATA  = 4'd4,  // передача 8 біт даних (Tx)
                     S_ACK_WR   = 4'd5,  // підтвердження даних від Slave
                     S_RD_DATA  = 4'd6,  // прийом 8 біт даних (Rx)
                     S_NACK_RD  = 4'd7,  // NACK від Master: байт останній
                     S_STOP     = 4'd8;  // умова STOP

    //--------------------------------------------------------------------------
    // Внутрішні регістри
    //--------------------------------------------------------------------------
    reg [3:0] state;      // поточний стан FSM
    reg [1:0] phase;      // номер фази біта (0..3)
    reg [7:0] div_cnt;    // дільник тактової частоти (0..TICK_DIV-1)
    reg [2:0] bit_cnt;    // лічильник бітів (7..0)
    reg       rw_reg;     // збережений напрям обміну
    reg [7:0] data_reg;   // збережений байт для запису
    reg       sda_low;    // '1' - Master тягне SDA в '0', '0' - відпускає

    //--------------------------------------------------------------------------
    // Строби та відкритий стік
    //--------------------------------------------------------------------------
    wire tick      = (div_cnt == TICK_DIV - 1);
    wire bit_end   = tick && (phase == 2'd3);   // кінець біта
    wire bit_mid   = tick && (phase == 2'd2);   // середина SCL = 1
    wire accept    = (state == S_IDLE) && start;

    assign sda = sda_low ? 1'b0 : 1'bz;         // '1' формує pull-up

    //--------------------------------------------------------------------------
    // Передавач: спочатку {addr, rw}, після ACK - байт даних
    //--------------------------------------------------------------------------
    wire tx_bit;
    i2c_tx u_tx (
        .clk     (clk),
        .rst     (rst),
        .load    (accept || (bit_end && state == S_ACK_ADDR)),
        .shift   (bit_end && (state == S_ADDR || state == S_WR_DATA)),
        .din     ((state == S_IDLE) ? {addr, rw} : data_reg),
        .bit_out (tx_bit)
    );

    //--------------------------------------------------------------------------
    // Приймач: зчитує SDA в середині високого рівня SCL
    //--------------------------------------------------------------------------
    wire       sda_sync;
    wire [7:0] rx_byte;
    i2c_rx u_rx (
        .clk      (clk),
        .rst      (rst),
        .sda_in   (sda),
        .sample   (bit_mid && state == S_RD_DATA),
        .sda_sync (sda_sync),
        .dout     (rx_byte)
    );

    //--------------------------------------------------------------------------
    // Дільник частоти та керуючий автомат
    //--------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            phase     <= 2'd0;
            div_cnt   <= 8'd0;
            bit_cnt   <= 3'd7;
            rw_reg    <= 1'b0;
            data_reg  <= 8'd0;
            sda_low   <= 1'b0;
            scl       <= 1'b1;
            busy      <= 1'b0;
            ack_error <= 1'b0;
            rd_valid  <= 1'b0;
            data_out  <= 8'd0;
        end else begin
            rd_valid <= 1'b0;                       // імпульс на один такт
            div_cnt  <= tick ? 8'd0 : div_cnt + 8'd1;

            if (state == S_IDLE) begin
                scl     <= 1'b1;
                sda_low <= 1'b0;
                phase   <= 2'd0;
                bit_cnt <= 3'd7;
                if (start) begin                    // фіксуємо параметри обміну
                    rw_reg    <= rw;
                    data_reg  <= data_in;
                    busy      <= 1'b1;
                    ack_error <= 1'b0;
                    div_cnt   <= 8'd0;              // синхронізуємо дільник
                    state     <= S_START;
                end
            end else if (tick) begin
                phase <= phase + 2'd1;              // 0 -> 1 -> 2 -> 3 -> 0
                case (state)
                    // START: SDA 1->0 при SCL = 1
                    S_START: begin
                        if (phase == 2'd1) sda_low <= 1'b1;
                        if (phase == 2'd3) begin
                            scl   <= 1'b0;
                            state <= S_ADDR;
                        end
                    end

                    // Передача адреси або даних
                    S_ADDR, S_WR_DATA: begin
                        if (phase == 2'd0) sda_low <= ~tx_bit;
                        if (phase == 2'd1) scl     <= 1'b1;
                        if (phase == 2'd3) begin
                            scl     <= 1'b0;
                            bit_cnt <= bit_cnt - 3'd1;      // після 0 знову 7
                            if (bit_cnt == 3'd0)
                                state <= (state == S_ADDR) ? S_ACK_ADDR : S_ACK_WR;
                        end
                    end

                    // Підтвердження від Slave: '0' - ACK, '1' - NACK
                    S_ACK_ADDR, S_ACK_WR: begin
                        if (phase == 2'd0) sda_low <= 1'b0; // відпускаємо SDA
                        if (phase == 2'd1) scl     <= 1'b1;
                        if (phase == 2'd2 && sda_sync) ack_error <= 1'b1;
                        if (phase == 2'd3) begin
                            scl <= 1'b0;
                            if (state == S_ACK_WR || ack_error) state <= S_STOP;
                            else if (rw_reg)                    state <= S_RD_DATA;
                            else                                state <= S_WR_DATA;
                        end
                    end

                    // Прийом даних: SDA відпущено, біти збирає i2c_rx
                    S_RD_DATA: begin
                        if (phase == 2'd0) sda_low <= 1'b0;
                        if (phase == 2'd1) scl     <= 1'b1;
                        if (phase == 2'd3) begin
                            scl     <= 1'b0;
                            bit_cnt <= bit_cnt - 3'd1;
                            if (bit_cnt == 3'd0) begin
                                data_out <= rx_byte;
                                rd_valid <= 1'b1;
                                state    <= S_NACK_RD;
                            end
                        end
                    end

                    // NACK від Master: SDA лишається '1'
                    S_NACK_RD: begin
                        if (phase == 2'd0) sda_low <= 1'b0;
                        if (phase == 2'd1) scl     <= 1'b1;
                        if (phase == 2'd3) begin
                            scl   <= 1'b0;
                            state <= S_STOP;
                        end
                    end

                    // STOP: SDA 0->1 при SCL = 1, через 5 мкс після фронту SCL
                    S_STOP: begin
                        if (phase == 2'd0) sda_low <= 1'b1;
                        if (phase == 2'd1) scl     <= 1'b1;
                        if (phase == 2'd3) begin
                            sda_low <= 1'b0;
                            busy    <= 1'b0;
                            state   <= S_IDLE;
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
