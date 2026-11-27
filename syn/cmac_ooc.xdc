# cmac_ooc.xdc - out-of-context constraints for CMAC (IM-02)
# 300 MHz target on the ZCU104 device. In out-of-context runs the block's
# I/O paths are left unconstrained: in a real system every CMAC port sits
# between flip-flops (IF-06 registered readies, registered outputs), so the
# reg-to-reg paths inside CMAC are what this run measures.
create_clock -period 3.333 -name aclk [get_ports aclk]
