.syntax unified
.thumb
.text
.global _start
.thumb_func
_start:
    push {r4, lr}
    adr r0, cmd
    ldr r3, sysaddr
    blx r3
    pop {r4, pc}
    .balign 4
sysaddr:
    .word 0x00016dc4
cmd:
    .asciz "sh /mnt/us/KinAMP/bt_menu.sh >/dev/null 2>&1 &"
