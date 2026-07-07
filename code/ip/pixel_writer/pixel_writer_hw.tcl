# TCL File for pixel_writer QSys component
# Slave Avalon-MM que escreve pixels RGB565 no framebuffer da SRAM
# (conduit fb_* exportado ate o sram_arbiter no top-level)

package require -exact sopc 10.0

set_module_property DESCRIPTION "Escreve pixels RGB565 no framebuffer da SRAM via conduit"
set_module_property NAME pixel_writer
set_module_property VERSION 1.0
set_module_property INTERNAL false
set_module_property GROUP "Projeto Final"
set_module_property DISPLAY_NAME "Framebuffer Pixel Writer"
set_module_property TOP_LEVEL_HDL_FILE pixel_writer.vhd
set_module_property TOP_LEVEL_HDL_MODULE pixel_writer
set_module_property INSTANTIATE_IN_SYSTEM_MODULE true
set_module_property EDITABLE true
set_module_property ANALYZE_HDL TRUE

# files
add_file pixel_writer.vhd {SYNTHESIS SIMULATION}

# clock interface
add_interface clock clock end
set_interface_property clock ENABLED true
add_interface_port clock clk clk Input 1

# reset interface
add_interface reset reset end
set_interface_property reset associatedClock clock
set_interface_property reset synchronousEdges DEASSERT
set_interface_property reset ASSOCIATED_CLOCK clock
set_interface_property reset ENABLED true
add_interface_port reset reset_n reset_n Input 1

# Avalon-MM slave interface (com waitrequest -> wait states dinamicos)
add_interface s1 avalon end
set_interface_property s1 addressAlignment NATIVE
set_interface_property s1 associatedClock clock
set_interface_property s1 associatedReset reset
set_interface_property s1 burstOnBurstBoundariesOnly false
set_interface_property s1 explicitAddressSpan 0
set_interface_property s1 holdTime 0
set_interface_property s1 isMemoryDevice false
set_interface_property s1 isNonVolatileStorage false
set_interface_property s1 linewrapBursts false
set_interface_property s1 maximumPendingReadTransactions 0
set_interface_property s1 printableDevice false
set_interface_property s1 readLatency 0
set_interface_property s1 readWaitTime 0
set_interface_property s1 setupTime 0
set_interface_property s1 timingUnits Nanoseconds
set_interface_property s1 writeWaitTime 0
set_interface_property s1 ASSOCIATED_CLOCK clock
set_interface_property s1 ENABLED true

add_interface_port s1 chipselect chipselect Input 1
add_interface_port s1 address address Input 2
add_interface_port s1 write write Input 1
add_interface_port s1 writedata writedata Input 32
add_interface_port s1 read read Input 1
add_interface_port s1 readdata readdata Output 32
add_interface_port s1 waitrequest waitrequest Output 1

# conduit para o arbitro da SRAM no top-level
add_interface fb conduit end
set_interface_property fb ENABLED true
add_interface_port fb fb_addr export Output 17
add_interface_port fb fb_data export Output 16
add_interface_port fb fb_we   export Output 1
add_interface_port fb fb_ack  export Input  1
