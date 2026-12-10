`timescale 1ns / 1ps

module resonator_bank_tb;

    reg clk = 0;
    reg rst = 1;
    reg sample_en = 0;

    reg signed [23:0] x = 0;

    wire signed [31:0] mix;
    wire sample_valid;
    wire busy;

    resonator_bank #(
        .NUM_MODES(5),
        .MEM_FILE("modal_coeffs.mem")
    ) uut (
        .clk(clk),
        .rst(rst),
        .sample_en(sample_en),
        .x(x),
        .mix(mix),
        .sample_valid(sample_valid),
        .busy(busy)
    );

    // 25 MHz clock
    always #20 clk = ~clk;

    // Advance by one audio sample
    task advance_sample;
        input signed [23:0] excitation;

        begin
            @(negedge clk);

            while (busy)
                @(negedge clk);

            x = excitation;
            sample_en = 1;

            @(negedge clk);
            sample_en = 0;
            x = 0;

            while (!sample_valid)
                @(negedge clk);
        end
    endtask

    integer i;
    integer outfile;

    initial begin
        repeat (3) @(negedge clk);
        rst = 0;

        outfile = $fopen("audio_samples.csv", "w");

        $fdisplay(outfile, "n,sample");

        // unit-amplitude impulse
        advance_sample(24'sd1048576);

        $fdisplay(outfile, "%0d,%0d", 0, mix);

        // observe 0.5 seconds of audio
        for (i = 1; i < 24000; i = i+1) begin
            advance_sample(24'sd0);
            $fdisplay(outfile, "%0d,%0d", i, mix);
        end
        
        $fclose(outfile);
        $finish;
    end

    // detect simulation failing to complete
    initial begin
        #100000000;
        $display("Simulation timeout");
        $finish;
    end

endmodule