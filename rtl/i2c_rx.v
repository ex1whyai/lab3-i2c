`timescale 1ns / 1ps
//==============================================================================
// Модуль : i2c_rx
// Опис   : приймач (Rx) - синхронізатор лінії SDA та зсувний регістр,
//          що збирає байт із послідовного потоку (старший біт першим)
// Мова   : Verilog-2001
//==============================================================================
module i2c_rx (
    input  wire       clk,      // системний такт
    input  wire       rst,      // синхронне скидання, активний рівень '1'
    input  wire       sda_in,   // лінія SDA безпосередньо з шини
    input  wire       sample,   // строб: зчитати черговий біт даних
    output wire       sda_sync, // синхронізований рівень SDA (для читання ACK)
    output reg  [7:0] dout      // зібраний байт
);
    reg [1:0] sync;             // два тригери захисту від метастабільності

    assign sda_sync = sync[1];

    always @(posedge clk) begin
        if (rst) begin
            sync <= 2'b11;      // шина у спокої: SDA = 1
            dout <= 8'd0;
        end else begin
            sync <= {sync[0], sda_in};
            if (sample) dout <= {dout[6:0], sda_sync};
        end
    end
endmodule
