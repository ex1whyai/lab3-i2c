`timescale 1ns / 1ps
//==============================================================================
// Модуль : i2c_tx
// Опис   : передавач (Tx) - зсувний регістр, що видає байт старшим бітом уперед
// Мова   : Verilog-2001
//==============================================================================
module i2c_tx (
    input  wire       clk,      // системний такт
    input  wire       rst,      // синхронне скидання, активний рівень '1'
    input  wire       load,     // завантажити новий байт із din
    input  wire       shift,    // перейти до наступного біта
    input  wire [7:0] din,      // байт для передачі
    output wire       bit_out   // поточний біт (старший біт регістра)
);
    reg [7:0] shreg;            // зсувний регістр передавача

    assign bit_out = shreg[7];

    always @(posedge clk) begin
        if (rst)        shreg <= 8'hFF;               // '1' = лінію відпущено
        else if (load)  shreg <= din;
        else if (shift) shreg <= {shreg[6:0], 1'b1};
    end
endmodule
