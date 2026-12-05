module sample_enable #(
    parameter DIVISOR = 521,
    parameter COUNT_WIDTH = $clog2(DIVISOR)
)(  input wire clk,
    input wire rst,

    output wire sample_en
);

    reg [COUNT_WIDTH-1:0] count;

    assign sample_en = (count == DIVISOR-1);

    always @(posedge clk) begin
        if (rst)
            count <= 0;
        else if (sample_en)
            count <= 0;
        else
            count <= count + 1'b1;
    end

endmodule