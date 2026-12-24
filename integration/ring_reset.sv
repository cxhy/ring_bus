`timescale 1ns/1ps
module ring_reset (
    input  logic clk, reset_req,
    input  logic [3:0] clear_ack,
    output logic clear_req, rst_n
);
    typedef enum logic [2:0] {
        WAIT_IDLE   = 3'b000,
        CLEAR       = 3'b010,
        WAIT_RETURN = 3'b100,
        RUN         = 3'b001
    } phase_t;
    phase_t phase;

    assign clear_req = phase[1];
    assign rst_n = phase[0];

    always_ff @(posedge clk) begin
        if (reset_req) begin
            phase <= WAIT_IDLE;
        end else begin
            case (phase)
                WAIT_IDLE:   if (clear_ack == 4'h0) phase <= CLEAR;
                CLEAR:       if (clear_ack == 4'hf) phase <= WAIT_RETURN;
                WAIT_RETURN: if (clear_ack == 4'h0) phase <= RUN;
                RUN:         phase <= RUN;
                default:     phase <= WAIT_IDLE;
            endcase
        end
    end
endmodule
