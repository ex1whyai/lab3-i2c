`timescale 1ns / 1ps
//==============================================================================
// Тестбенч : tb_i2c_master
// Перевіряє: i2c_master (запис і читання) разом із моделлю Slave
//
// Тест 1: запис 0x9A у Slave 0x48        -> ACK, Slave прийняв 0x9A
// Тест 2: читання зі Slave 0x48          -> Master прийняв 0xB9, NACK, STOP
// Тест 3: запис за адресою 0x49          -> NACK, ack_error = 1, даних немає
// Додатково вимірюються часові параметри шини (I2C Standard-mode).
//==============================================================================
module tb_i2c_master;
    localparam [6:0] SLAVE_ADDR = 7'h48;   // адреса моделі Slave
    localparam [7:0] WR_BYTE    = 8'h9A;   // байт, який записує Master
    localparam [7:0] RD_BYTE    = 8'hB9;   // байт, який віддає Slave

    reg        clk = 1'b0, rst = 1'b1, start = 1'b0, rw = 1'b0;
    reg  [6:0] addr = SLAVE_ADDR;
    reg  [7:0] data_in = 8'h00;
    wire [7:0] data_out;
    wire       rd_valid, busy, ack_error, scl;
    tri1       sda;                        // tri1 замінює pull-up резистор

    i2c_master #(.CLK_FREQ(50_000_000), .I2C_FREQ(100_000)) uut (
        .clk(clk), .rst(rst), .start(start), .rw(rw), .addr(addr),
        .data_in(data_in), .data_out(data_out), .rd_valid(rd_valid),
        .busy(busy), .ack_error(ack_error), .scl(scl), .sda(sda)
    );

    always #10 clk = ~clk;                 // 50 МГц, період 20 нс

    //--------------------------------------------------------------------------
    // Модель Slave: START/STOP, прийом байтів, ACK, видача байта при читанні
    //--------------------------------------------------------------------------
    reg        slave_sda_low = 1'b0;       // '1' - Slave тягне SDA в '0'
    reg        active    = 1'b0;           // обмін триває (між START і STOP)
    reg        is_addr   = 1'b1;           // приймається байт адреси
    reg        reading   = 1'b0;           // Slave віддає дані
    reg        got_nack  = 1'b0;           // Master завершив читання (NACK)
    reg  [3:0] cnt       = 4'd0;           // номер біта, 9 - такт ACK
    reg  [7:0] sh        = 8'd0;           // зсувний регістр Slave
    reg  [7:0] slave_addr_byte = 8'd0;     // прийнятий байт адреси
    reg  [7:0] slave_data_byte = 8'd0;     // прийнятий байт даних
    integer    data_cnt  = 0;              // кількість прийнятих байтів даних
    integer    stop_cnt  = 0;              // кількість умов STOP
    integer    valid_cnt = 0;              // кількість імпульсів rd_valid

    assign sda = slave_sda_low ? 1'b0 : 1'bz;

    always @(negedge sda) if (scl === 1'b1 && !rst) begin   // умова START
        active = 1'b1; is_addr = 1'b1; reading = 1'b0; got_nack = 1'b0; cnt = 4'd0;
    end
    always @(posedge sda) if (scl === 1'b1 && !rst) begin   // умова STOP
        active = 1'b0; stop_cnt = stop_cnt + 1;
    end
    always @(posedge scl) if (active) begin                 // читання біта
        if (cnt < 4'd8) begin sh = {sh[6:0], sda}; cnt = cnt + 4'd1; end
        else if (cnt == 4'd9 && reading && !is_addr) got_nack = sda;
    end
    always @(negedge scl) if (active) begin
        #300;                                               // затримка Slave
        if (cnt == 4'd8) begin                              // байт завершено
            cnt = 4'd9;
            if (is_addr) begin
                slave_addr_byte = sh;
                slave_sda_low   = (sh[7:1] == SLAVE_ADDR);  // ACK своєї адреси
                reading         = sh[0] && slave_sda_low;
            end else if (reading) begin
                slave_sda_low   = 1'b0;                     // чекаємо ACK/NACK
            end else begin
                slave_data_byte = sh;
                data_cnt        = data_cnt + 1;
                slave_sda_low   = 1'b1;                     // ACK даних
            end
        end else if (cnt == 4'd9) begin                     // такт ACK завершено
            cnt = 4'd0; is_addr = 1'b0;
            slave_sda_low = reading && !got_nack && !RD_BYTE[7];
        end else if (reading && !is_addr && !got_nack) begin
            slave_sda_low = !RD_BYTE[7 - cnt];              // наступний біт
        end
    end
    always @(posedge clk) if (rd_valid) valid_cnt = valid_cnt + 1;

    //--------------------------------------------------------------------------
    // Вимірювання часових параметрів шини
    //--------------------------------------------------------------------------
    realtime t_rise = 0, t_fall = 0, t_start = 0, t_stop = 0;
    realtime t_low = 1e9, t_high = 1e9, t_hdsta = 1e9, t_susto = 1e9, t_buf = 1e9;
    realtime per_min = 1e9, per_max = 0;

    always @(negedge sda) if (scl === 1'b1 && !rst) begin
        if (t_stop > 0 && $realtime - t_stop < t_buf) t_buf = $realtime - t_stop;
        t_start = $realtime;
    end
    always @(posedge sda) if (scl === 1'b1 && !rst) begin
        if ($realtime - t_rise < t_susto) t_susto = $realtime - t_rise;
        t_stop = $realtime;
    end
    always @(posedge scl) if (busy === 1'b1) begin
        if ($realtime - t_fall < t_low) t_low = $realtime - t_fall;
        if (t_rise > t_start) begin
            if ($realtime - t_rise < per_min) per_min = $realtime - t_rise;
            if ($realtime - t_rise > per_max) per_max = $realtime - t_rise;
        end
        t_rise = $realtime;
    end
    always @(negedge scl) if (busy === 1'b1) begin
        if (t_rise > t_start) begin
            if ($realtime - t_rise < t_high) t_high = $realtime - t_rise;
        end else if ($realtime - t_start < t_hdsta) t_hdsta = $realtime - t_start;
        t_fall = $realtime;
    end

    //--------------------------------------------------------------------------
    // Перевірка умови та один сеанс обміну
    //--------------------------------------------------------------------------
    integer errors = 0;
    realtime t0;

    task check(input ok, input [8*34-1:0] what);
        if (ok !== 1'b1) begin
            errors = errors + 1;
            $display("[%0t] ERROR: %0s", $realtime, what);
        end
    endtask

    task transfer(input [6:0] a, input dir, input [7:0] d);
        begin
            @(negedge clk);
            addr = a; rw = dir; data_in = d; start = 1'b1;
            repeat (2) @(negedge clk);
            start = 1'b0;
            t0 = $realtime;
            wait (busy == 1'b0);
            #1000;                         // пауза для наочності осцилограм
        end
    endtask

    //--------------------------------------------------------------------------
    // Сценарій
    //--------------------------------------------------------------------------
    initial begin
        $timeformat(-6, 2, " us", 0);
        $dumpfile("tb_i2c_master.vcd");
        $dumpvars(0, tb_i2c_master);
        #100 rst = 1'b0;
        #100;

        transfer(SLAVE_ADDR, 1'b0, WR_BYTE);
        check(slave_addr_byte === 8'h90, "test 1: address byte");
        check(slave_data_byte === WR_BYTE && data_cnt == 1, "test 1: data byte");
        check(ack_error === 1'b0 && stop_cnt == 1, "test 1: ACK / STOP");
        if (errors == 0) $display("[%0t] Test 1 PASSED: write addr byte 0x%h, data 0x%h, ACK",
                                  $realtime, slave_addr_byte, slave_data_byte);

        transfer(SLAVE_ADDR, 1'b1, 8'h00);
        check(slave_addr_byte === 8'h91, "test 2: address byte");
        check(data_out === RD_BYTE && valid_cnt == 1, "test 2: data_out / rd_valid");
        check(got_nack === 1'b1 && ack_error === 1'b0 && stop_cnt == 2, "test 2: NACK / STOP");
        if (errors == 0) $display("[%0t] Test 2 PASSED: read  addr byte 0x%h, data 0x%h, master NACK",
                                  $realtime, slave_addr_byte, data_out);

        transfer(SLAVE_ADDR + 7'd1, 1'b0, 8'hAA);
        check(ack_error === 1'b1, "test 3: ack_error");
        check(data_cnt == 1 && stop_cnt == 3, "test 3: no data / STOP");
        if (errors == 0) $display("[%0t] Test 3 PASSED: addr 0x49 not acknowledged, ack_error = 1, no data sent",
                                  $realtime);

        check(per_min == 10000 && per_max == 10000, "SCL period");
        check(t_low   >= 4700, "tLOW");
        check(t_high  >= 4000, "tHIGH");
        check(t_hdsta >= 4000, "tHD;STA");
        check(t_susto >= 4000, "tSU;STO");
        check(t_buf   >= 4700, "tBUF");
        $display("SCL period = %0.0f ns, tLOW = %0.0f, tHIGH = %0.0f, tHD;STA = %0.0f, tSU;STO = %0.0f, tBUF = %0.0f",
                 per_max, t_low, t_high, t_hdsta, t_susto, t_buf);

        if (errors == 0) $display("=== ALL TESTS PASSED ===");
        else             $display("=== TESTS FAILED, errors: %0d ===", errors);
        $finish;
    end

    initial begin                          // захист від зависання
        #2_000_000;
        $display("ERROR: simulation timeout");
        $finish;
    end
endmodule
