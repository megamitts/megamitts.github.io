; ============================================================================
;  CHRISTMAS TREE OF DOOM
;  A Commodore 64 arcade game - Christmas Chaos 2026 game jam
;  6502 assembly, ACME assembler.  PAL C64, joystick port 2 (or WASD + SPACE).
;
;  MEMORY MAP (all of it is reserved by this game; the KERNAL and BASIC ROMs are
;  banked out with $01=$35 once the game is running, so all 64K is ours)
;
;    $0002-$00FF   zero page: temporaries and pointers
;    $0801-$080C   BASIC stub  (10 SYS 2064)
;    $0810-$3BFF   program code and small tables
;    $3C00-$3FFF   game variables (zeroed on start, never part of the PRG)
;    $4000-$43E7   screen RAM            (VIC bank 1, $DD00 = %..10)
;    $43F8-$43FF   sprite pointers
;    $4800-$4FFF   character set  (0-63 copied from ROM at start, 64-134 ours)
;    $5000-$57FF   sprite shapes  (blocks 64-94)
;    $5800-$7FFF   generated data: tree map, tables, music
;    $D000-$DFFF   VIC-II, SID, colour RAM, CIA
;
;  SPRITE ALLOCATION
;    0      the elf (also the explosion when he is hit)
;    1-3    player baubles (max three on screen at once)
;    4-7    multiplexed enemy objects: up to 10 objects are sorted by Y every
;           frame and the four hardware sprites are re-programmed by chained
;           raster interrupts as each one becomes free.
;
;  THE TREE
;    The giant tree is drawn with multicolour character graphics, the star with
;    hires characters; both animate by rewriting colour RAM / character shapes.
; ============================================================================

!cpu 6510

; ---------------------------------------------------------------- hardware
VIC      = $d000
SPR_X    = $d000           ; x,y pairs
SPR_MSB  = $d010
VCTL1    = $d011
RASTER   = $d012
SPR_EN   = $d015
VCTL2    = $d016
SPR_YEXP = $d017
VMEM     = $d018
IRQFLAG  = $d019
IRQMASK  = $d01a
SPR_PRI  = $d01b
SPR_MC   = $d01c
SPR_XEXP = $d01d
BORDER   = $d020
BGCOL    = $d021
BGCOL1   = $d022
BGCOL2   = $d023
SPR_MC0  = $d025
SPR_MC1  = $d026
SPR_COL  = $d027
SID      = $d400
SID_V1   = $d400
SID_V2   = $d407
SID_V3   = $d40e
SID_VOL  = $d418
CIA1_PRA = $dc00
CIA1_PRB = $dc01
CIA1_DDRA= $dc02
CIA1_DDRB= $dc03
CIA1_ICR = $dc0d
CIA2_PRA = $dd00
CIA2_DDRA= $dd02
CIA2_ICR = $dd0d
COLRAM   = $d800

SCREEN   = $4000
SPRPTR   = $43f8
CHARSET  = $4800

; ---------------------------------------------------------------- game constants
NOBJ     = 10              ; enemy object pool size
SPR_Y0   = 50              ; hardware Y of the first screen pixel row (row 0 of the screen)
SPR_X0   = 24              ; hardware X of the first screen pixel column
TREE_CXC = 92              ; tree centre, in cx units (pixels/2)
BOSS_MAX = 240             ; boss hit points (8 per bar cell, 30 cells)
PLY_MINY = 128
PLY_MAXY = 206
PLY_MINX = 24
PLY_MAXX = 320

; object types
T_EB = 1                   ; enemy bauble
T_LI = 2                   ; fairy light
T_BR = 3                   ; falling branch
T_TI = 4                   ; tinsel sweep
T_AN = 5                   ; angry (homing) bauble
T_CA = 6                   ; killer candy cane
T_FL = 7                   ; exploding fairy lights
T_FS = 8                   ; flying star
T_ST = 9                   ; star shot
T_OR = 10                  ; big energy orb
T_PU = 11                  ; power-up gift
T_EX = 12                  ; explosion (harmless)

; game states
ST_TITLE  = 0
ST_INTRO  = 1
ST_PLAY   = 2
ST_BOOM   = 3              ; tree exploding
ST_WIN    = 4
ST_OVER   = 5

; sfx ids
SFX_SHOOT = 0
SFX_HIT   = 1
SFX_EXPL  = 2
SFX_PHURT = 3
SFX_POWER = 4
SFX_DROP  = 5
SFX_STAR  = 6
SFX_TINS  = 7
SFX_PHASE = 8
SFX_LIGHT = 9
SFX_ORB   = 10
SFX_START = 11
SFX_BONUS = 12

; ---------------------------------------------------------------- zero page
zp_frame = $02             ; free-running frame counter (IRQ)
zp_vbl   = $03             ; set by the frame IRQ, cleared by the main loop
zp_t0    = $04
zp_t1    = $05
zp_t2    = $06
zp_t3    = $07
zp_t4    = $08
zp_t5    = $09
zp_t6    = $0a
zp_t7    = $0b
zp_p0    = $0c             ; 16 bit pointers
zp_p1    = $0e
zp_rnd   = $10
zp_scnt  = $11             ; sorted object count
zp_muxk  = $12             ; next sorted index to hand to the multiplexer
zp_irqm  = $13             ; 0 = frame irq next, 1 = mux irq next
zp_d010  = $14             ; shadow of $d010
zp_d015  = $15             ; shadow of $d015
zp_d017  = $16
zp_d01d  = $17
zp_shk_x = $18             ; screen shake offsets applied by the IRQ
zp_shk_y = $19
zp_key   = $1a
zp_tkey  = $1b
zp_tidx  = $1c

; ---------------------------------------------------------------- variables ($3C00..)
V        = $3c00
state    = V+0
inp      = V+1             ; bit0 up,1 down,2 left,3 right,4 fire
inp_old  = V+2
score0   = V+3             ; BCD, low byte first
score1   = V+4
score2   = V+5
hi0      = V+6
hi1      = V+7
hi2      = V+8
lives    = V+9
weapon   = V+10            ; 0..3
golden   = V+11            ; golden bauble time left (x4 frames)
px_l     = V+12
px_h     = V+13
py       = V+14
pstate   = V+15            ; 0 alive, 1 exploding, 2 waiting to respawn
ptimer   = V+16
pinv     = V+17            ; invulnerable timer
pcool    = V+18            ; fire cool-down
panim    = V+19
pcx      = V+20            ; elf centre x (cx units) and y
pcy      = V+21
bhp      = V+22            ; boss hit points
bphase   = V+23
btimer   = V+24
batk     = V+25
bacnt    = V+26
bastep   = V+27
bflash   = V+28
shake    = V+29
caption  = V+30            ; caption timer
state_t  = V+31            ; generic state timer (lo)
state_th = V+32
putimer  = V+33            ; power-up drop timer (x4 frames)
tanim    = V+34            ; tree animation counter
hudflag  = V+35            ; bit0 score dirty, bit1 lives, bit2 weapon, bit3 bar
bar_shown= V+36
song_id  = V+37
sfx_act  = V+38
sfx_pri  = V+39
sfx_dur  = V+40
sfx_flo  = V+41
sfx_fhi  = V+42
sfx_slo  = V+43
sfx_shi  = V+44
sfx_wav  = V+45
mv_cnt0  = V+46            ; music voice 0..2 frame counters
mv_cnt1  = V+47
mv_cnt2  = V+48
mv_pos0  = V+49            ; stream positions (offset from stream start)
mv_pos1  = V+50
mv_pos2  = V+51
mu_unit  = V+52            ; frames per music unit
mu_loop  = V+53
mu_on    = V+54
spd      = V+55            ; projectile speed class (0 slow, 1 fast)
fadeout  = V+56
eye_dir  = V+57
tune_chg = V+58
intro_t  = V+59
snow_tmr = V+60
winbonus = V+61
newhi    = V+62
atkcount = V+63
cheat    = V+64

b_act    = V+72            ; 3 player bullets
b_xl     = V+75
b_xh     = V+78
b_y      = V+81
b_dx     = V+84
b_gold   = V+87

; enemy object pool arrays (NOBJ entries each)
o_type   = V+96
o_xl     = V+106
o_xh     = V+116
o_yl     = V+126
o_yh     = V+136
o_dx     = V+146
o_dy     = V+156
o_t1     = V+166
o_t2     = V+176
o_col    = V+186
o_sxl    = V+196
o_sxh    = V+206
o_sy     = V+216
o_cx     = V+226
o_cy     = V+236
o_ptr    = V+246           ; sprite block for this frame
sord     = V+256           ; sorted index list (NOBJ)
snow_x   = V+272           ; 16 snow flakes
snow_y   = V+288

; spawn parameters, collision loop indices and misc temporaries
sp_xl    = V+66
sp_xh    = V+67
sp_y     = V+68
sp_dx    = V+69
sp_dy    = V+70
sp_t1    = V+71
mb_lo    = V+320           ; music stream base pointers (3 voices)
mb_hi    = V+323
sp_t2    = V+330
sp_col   = V+331
ci_b     = V+332
ci_o     = V+333
d_l      = V+334
d_h      = V+335
ac_i     = V+336
ac_j     = V+337
hit_x    = V+338
hit_y    = V+339
aim_sx   = V+340
aim_sy   = V+341
; ============================================================================
;  BASIC stub, system initialisation, raster IRQ + sprite multiplexer,
;  SID music and sound effect engine
; ============================================================================
* = $0801
        !byte $0b,$08,$0a,$00,$9e      ; 10 SYS 2064
        !text "2064"
        !byte $00,$00,$00

* = $0810
init:
        sei
        cld
        ldx #$ff
        txs
        lda #$7f                        ; no CIA interrupts (we scan keys/joystick ourselves)
        sta CIA1_ICR
        sta CIA2_ICR
        lda CIA1_ICR
        lda CIA2_ICR
        lda #0
        sta IRQMASK
        lda #$ff
        sta IRQFLAG

        ; --- copy the ROM glyphs for screen codes 0-63 into our character set
        lda #$33                        ; CHARGEN ROM visible, I/O off
        sta $01
        ldy #0
-       lda $d000,y
        sta CHARSET,y
        lda $d100,y
        sta CHARSET+$100,y
        iny
        bne -
        lda #$35                        ; RAM + I/O, no ROMs: the whole machine is ours
        sta $01

        ; --- interrupt vectors live in the RAM under the KERNAL now
        lda #<nmi_rti
        sta $fffa
        lda #>nmi_rti
        sta $fffb
        lda #<irq
        sta $fffe
        lda #>irq
        sta $ffff

        ; --- clear variables
        lda #0
        tay
-       sta V,y
        sta V+$100,y
        sta V+$200,y
        sta V+$300,y
        iny
        bne -

        ; --- VIC-II: bank 1, screen $4000, charset $4800, multicolour text mode
        lda CIA2_DDRA
        ora #3
        sta CIA2_DDRA
        lda CIA2_PRA
        and #$fc
        ora #2                          ; %10 = bank 1 ($4000-$7FFF)
        sta CIA2_PRA
        lda #$02                        ; screen offset 0, charset offset $0800
        sta VMEM
        lda #$18
        sta VCTL2
        lda #$1b
        sta VCTL1
        lda #0
        sta BORDER
        sta BGCOL
        lda #5
        sta BGCOL1                      ; dark green
        lda #13
        sta BGCOL2                      ; light green
        lda #1
        sta SPR_MC0                     ; sprite multicolour 1: white
        lda #2
        sta SPR_MC1                     ; sprite multicolour 2: red
        lda #$ff
        sta SPR_MC
        lda #0
        sta SPR_PRI
        sta SPR_EN
        sta SPR_XEXP
        sta SPR_YEXP
        lda #3
        sta zp_shk_y
        lda #$a5
        sta zp_rnd

        ; --- SID
        ldx #$18
        lda #0
-       sta SID,x
        dex
        bpl -
        lda #$0f
        sta SID_VOL
        lda #$08                        ; pulse width $0800 on all voices
        sta SID_V1+3
        sta SID_V2+3
        sta SID_V3+3

        jsr clear_pool
        jsr title_start

        ; --- raster interrupt at line $FC drives everything
        lda #$fc
        sta RASTER
        lda VCTL1
        and #$7f
        sta VCTL1
        lda #1
        sta IRQMASK
        lda #0
        sta zp_irqm
        cli

main_loop:
        lda zp_vbl
        beq main_loop
        lda #0
        sta zp_vbl
        jsr read_input
        lda state
        asl
        tax
        lda state_jt,x
        sta zp_p0
        lda state_jt+1,x
        sta zp_p0+1
        jsr jmp_p0
        jsr build_sprites
        !ifdef DEBUGFPS {
        inc V+402
        bne +
        inc V+403
+       lda V+401
        jsr dbg_hex
        sta SCREEN+24*40+0
        stx SCREEN+24*40+1
        lda V+400
        jsr dbg_hex
        sta SCREEN+24*40+2
        stx SCREEN+24*40+3
        lda V+403
        jsr dbg_hex
        sta SCREEN+24*40+6
        stx SCREEN+24*40+7
        lda V+402
        jsr dbg_hex
        sta SCREEN+24*40+8
        stx SCREEN+24*40+9
        }
        jmp main_loop

jmp_p0: jmp (zp_p0)

state_jt:
        !word title_run, intro_run, play_run, boom_run, win_run, over_run

nmi_rti: rti

; ============================================================================
;  RASTER IRQ
; ============================================================================
irq:
        pha
        txa
        pha
        tya
        pha
        ; save the shared zero-page temporaries ($04-$0f): the IRQ uses them,
        ; and the main program may be in the middle of a routine that does too
        ldx #11
-       lda $04,x
        pha
        dex
        bpl -
        cld
        lda #1
        sta IRQFLAG                     ; acknowledge
        lda zp_irqm
        bne mux_irq

        ; ---------------- frame interrupt (line $FC, in the bottom border) ----
        inc zp_frame
        !ifdef DEBUGFPS {
        inc V+400
        bne +
        inc V+401
+
        }
        lda zp_shk_x                    ; screen shake
        ora #$18
        sta VCTL2
        lda zp_shk_y
        ora #$18
        sta VCTL1
        jsr music_tick
        lda #1
        sta zp_vbl
irq_exit:
        ldx #0
-       pla
        sta $04,x
        inx
        cpx #12
        bne -
        pla
        tay
        pla
        tax
        pla
        rti

mux_irq:
@service:
        ldx zp_muxk
        lda sord,x
        tay
        txa
        and #3
        clc
        adc #4                          ; hardware sprite 4..7
        jsr put_obj
        inc zp_muxk
        lda zp_muxk
        cmp zp_scnt
        bcs @last
        tax
        lda sord,x
        tay
        lda o_sy,y
        sec
        sbc #3
        sta zp_t0
        lda RASTER
        clc
        adc #2
        cmp zp_t0
        bcs @service                    ; target line already (nearly) here: do it now
        lda zp_t0
        sta RASTER
        jmp irq_exit
@last:  lda #0
        sta zp_irqm
        lda #$fc
        sta RASTER
        jmp irq_exit

; ----------------------------------------------------------------------------
;  put_obj : A = hardware sprite (0-7), Y = object index
; ----------------------------------------------------------------------------
put_obj:
        sta zp_t0
        asl
        tax
        lda o_sxl,y
        sta SPR_X,x
        lda o_sy,y
        sta SPR_X+1,x
        ldx zp_t0
        lda bit_tab,x
        sta zp_t1                       ; mask
        eor #$ff
        sta zp_t2                       ; inverse mask
        lda o_sxh,y
        beq @nomsb
        lda zp_d010
        ora zp_t1
        jmp @sm
@nomsb: lda zp_d010
        and zp_t2
@sm:    sta zp_d010
        sta SPR_MSB
        lda o_ptr,y
        sta SPRPTR,x
        lda o_col,y
        sta SPR_COL,x
        ldx o_type,y
        lda t_flags,x
        sta zp_t3
        and #4
        beq @nx
        lda zp_d01d
        ora zp_t1
        jmp @sx
@nx:    lda zp_d01d
        and zp_t2
@sx:    sta zp_d01d
        sta SPR_XEXP
        lda zp_t3
        and #8
        beq @ny
        lda zp_d017
        ora zp_t1
        jmp @sy
@ny:    lda zp_d017
        and zp_t2
@sy:    sta zp_d017
        sta SPR_YEXP
        lda zp_d015
        ora zp_t1
        sta zp_d015
        sta SPR_EN
        rts

bit_tab: !byte 1,2,4,8,16,32,64,128

; ----------------------------------------------------------------------------
;  build_sprites : runs in the frame IRQ.  Programs sprites 0-3 (elf and baubles),
;  sorts the enemy pool by Y and programs the first four enemy sprites.
; ----------------------------------------------------------------------------
build_sprites:
        sei
        lda #0
        sta zp_d010
        sta zp_d015
        sta zp_d017
        sta zp_d01d
        ; ---- the elf
        lda pstate
        cmp #2
        beq @noply
        lda pinv
        beq @showply
        lda zp_frame
        and #2
        bne @noply
@showply:
        lda px_l
        sta SPR_X
        lda py
        sta SPR_X+1
        lda px_h
        beq +
        lda #1
        ora zp_d010
        sta zp_d010
+       lda zp_d015
        ora #1
        sta zp_d015
        lda pstate
        bne @exploding
        lda panim
        lsr
        lsr
        lsr
        and #1
        clc
        adc #SP_ELF1
        sta SPRPTR
        lda #5
        sta SPR_COL
        jmp @noply
@exploding:
        lda ptimer
        lsr
        lsr
        lsr
        and #3
        clc
        adc #SP_EXPL0
        sta SPRPTR
        lda #8
        sta SPR_COL
@noply:
        ; ---- the three bauble sprites
        ldx #0
@bl:    lda b_act,x
        beq @nob
        txa
        asl
        tay                             ; y = x*2
        lda b_xl,x
        sta SPR_X+2,y
        lda b_y,x
        sta SPR_X+3,y
        lda b_xh,x
        beq +
        lda bit_tab+1,x
        ora zp_d010
        sta zp_d010
+       lda bit_tab+1,x
        ora zp_d015
        sta zp_d015
        lda b_gold,x
        beq @normal
        lda #SP_PBG
        sta SPRPTR+1,x
        lda #7
        sta SPR_COL+1,x
        jmp @nob
@normal:
        lda weapon
        cmp #3
        bcs @expl
        lda #SP_PB
        sta SPRPTR+1,x
        lda #3
        sta SPR_COL+1,x
        jmp @nob
@expl:  lda #SP_PBX
        sta SPRPTR+1,x
        lda #8
        sta SPR_COL+1,x
@nob:   inx
        cpx #3
        bne @bl
        lda zp_d010
        sta SPR_MSB

        ; ---- sort the live objects by Y (insertion sort, stable)
        lda #0
        sta zp_scnt
        sta zp_tidx
@gather:
        ldx zp_tidx
        lda o_type,x
        beq @nxt
        lda o_sy,x
        sta zp_tkey
        ldy zp_scnt
@sh:    beq @pl
        ldx sord-1,y
        lda o_sy,x
        cmp zp_tkey
        bcc @pl
        beq @pl
        lda sord-1,y
        sta sord,y
        dey
        bne @sh
@pl:    lda zp_tidx
        sta sord,y
        inc zp_scnt
@nxt:   inc zp_tidx
        lda zp_tidx
        cmp #NOBJ
        bne @gather

        ; ---- first four sorted objects go straight to sprites 4..7
        ldx #0
@first: cpx zp_scnt
        bcs @fdone
        cpx #4
        bcs @fdone
        stx zp_t5
        lda sord,x
        tay
        txa
        clc
        adc #4
        jsr put_obj
        ldx zp_t5
        inx
        bne @first
@fdone:
        lda zp_d015
        sta SPR_EN
        lda zp_scnt                     ; more than four objects? chain the multiplexer
        cmp #5
        bcc @nomux
        lda sord+4
        tay
        lda o_sy,y
        sec
        sbc #3
        sta RASTER
        lda #1
        sta zp_irqm
        lda #4
        sta zp_muxk
@nomux: cli
        rts

; ============================================================================
;  MUSIC + SFX ENGINE
;  voice 0 = melody, voice 1 = bass, voice 2 = stabs (and owned by the sound
;  effects whenever one is playing, so effects never disturb the tune)
; ============================================================================
vox_off: !byte 0,7,14
vox_ctl: !byte $40,$10,$40          ; waveform without gate
vox_ad:  !byte $04,$05,$03
vox_sr:  !byte $a5,$c6,$03
vox_pw:  !byte $06,$08,$03          ; pulse width high byte

song_unit: !byte 9,12,6,12
song_loop: !byte 1,1,0,0

; start_song : A = 0 title, 1 jingle bells, 2 fanfare, 3 game over
start_song:
        sta zp_t4
        tay
        lda song_unit,y
        sta mu_unit
        lda song_loop,y
        sta mu_loop
        ldx #2
@sv:    txa
        asl
        asl
        clc
        adc zp_t4
        tay                             ; table index = voice*4 + song
        lda song_lo,y
        sta mb_lo,x
        lda song_hi,y
        sta mb_hi,x
        lda #0
        sta mv_cnt0,x
        sta mv_pos0,x
        ldy vox_off,x
        lda vox_ad,x
        sta SID+5,y
        lda vox_sr,x
        sta SID+6,y
        lda vox_pw,x
        sta SID+3,y
        lda #0
        sta SID+2,y
        lda vox_ctl,x
        sta SID+4,y
        dex
        bpl @sv
        lda #1
        sta mu_on
        rts

music_tick:
        jsr sfx_tick
        lda mu_on
        beq @done
        ldx #2
@v:     lda mb_hi,x
        beq @vn                         ; voice finished (non looping tune)
        lda mv_cnt0,x
        beq @next
        dec mv_cnt0,x
        lda mv_cnt0,x
        cmp #2
        bne @vn
        jsr voice_gate_off
        jmp @vn
@next:  lda mb_lo,x
        sta zp_p1
        lda mb_hi,x
        sta zp_p1+1
        ldy mv_pos0,x
        lda (zp_p1),y
        cmp #$ff
        bne @got
        lda mu_loop
        bne @restart
        lda #0
        sta mb_hi,x                     ; stop this voice
        jsr voice_gate_off
        jmp @vn
@restart:
        ldy #0
        lda (zp_p1),y
@got:   sta zp_t0                       ; pitch index
        iny
        lda (zp_p1),y                   ; duration in units
        sta zp_t1
        iny
        tya
        sta mv_pos0,x                   ; stream position for the next note
        lda #0
@mul:   clc
        adc mu_unit
        dec zp_t1
        bne @mul
        sta mv_cnt0,x
        lda zp_t0
        beq @rest
        jsr voice_note
        jmp @vn
@rest:  jsr voice_gate_off
@vn:    dex
        bpl @v
@done:  rts

; voice_note : X = voice, zp_t0 = pitch index
voice_note:
        stx zp_t2
        cpx #2
        bne @go
        lda sfx_act
        bne @skip
@go:    ldy vox_off,x
        ldx zp_t0
        lda pitch_lo,x
        sta SID,y
        lda pitch_hi,x
        sta SID+1,y
        ldx zp_t2
        lda vox_ctl,x
        ora #1
        sta SID+4,y
@skip:  ldx zp_t2
        rts

voice_gate_off:
        cpx #2
        bne @go
        lda sfx_act
        bne @skip
@go:    ldy vox_off,x
        lda vox_ctl,x
        sta SID+4,y
@skip:  rts

; ---------------------------------------------------------------- sound effects
; table columns: wave, freq lo, freq hi, step lo, step hi, duration, AD, SR, priority
sfx_wav_t: !byte $20,$80,$80,$80,$40,$10,$40,$20,$20,$80,$20,$40,$10
sfx_flo_t: !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
sfx_fhi_t: !byte $50,$30,$28,$40,$20,$30,$60,$18,$08,$50,$06,$20,$30
sfx_slo_t: !byte $00,$00,$90,$60,$00,$00,$00,$40,$00,$00,$20,$00,$00
sfx_shi_t: !byte $f6,$fe,$ff,$ff,$03,$02,$fd,$01,$01,$fd,$00,$02,$04
sfx_dur_t: !byte 7,4,28,45,14,10,8,30,50,8,24,20,8
sfx_ad_t:  !byte $04,$02,$08,$09,$03,$03,$03,$04,$0a,$03,$09,$03,$03
sfx_sr_t:  !byte $00,$00,$00,$00,$80,$80,$00,$00,$f5,$00,$80,$80,$80
sfx_pri_t: !byte 1,2,4,6,5,3,2,2,7,2,2,5,3

; sfx_play : A = effect id
sfx_play:
        tax
        lda sfx_act
        beq @start
        lda sfx_pri_t,x
        cmp sfx_pri
        bcc @no
@start: lda sfx_pri_t,x
        sta sfx_pri
        lda sfx_wav_t,x
        sta sfx_wav
        lda sfx_flo_t,x
        sta sfx_flo
        lda sfx_fhi_t,x
        sta sfx_fhi
        lda sfx_slo_t,x
        sta sfx_slo
        lda sfx_shi_t,x
        sta sfx_shi
        lda sfx_dur_t,x
        sta sfx_dur
        lda #0
        sta SID_V3+4                    ; gate off first so the envelope retriggers
        lda sfx_ad_t,x
        sta SID_V3+5
        lda sfx_sr_t,x
        sta SID_V3+6
        lda sfx_flo
        sta SID_V3
        lda sfx_fhi
        sta SID_V3+1
        lda sfx_wav
        ora #1
        sta SID_V3+4
        lda #1
        sta sfx_act
@no:    rts

sfx_tick:
        lda sfx_act
        beq @done
        dec sfx_dur
        beq @end
        clc
        lda sfx_flo
        adc sfx_slo
        sta sfx_flo
        lda sfx_fhi
        adc sfx_shi
        sta sfx_fhi
        sta SID_V3+1
        lda sfx_flo
        sta SID_V3
@done:  rts
@end:   lda sfx_wav
        sta SID_V3+4                    ; gate off -> release
        lda vox_ad+2
        sta SID_V3+5
        lda vox_sr+2
        sta SID_V3+6
        lda vox_pw+2
        sta SID_V3+3
        lda #0
        sta sfx_act
        sta sfx_pri
        rts

; silence everything (between screens)
sound_off:
        lda #0
        sta mu_on
        sta sfx_act
        sta sfx_pri
        sta SID_V1+4
        sta SID_V2+4
        sta SID_V3+4
        ldx #2
        lda #0
@z:     sta mb_hi,x
        dex
        bpl @z
        rts

!ifdef DEBUGFPS {
; dbg_hex : A -> A = high digit screen code, X = low digit screen code
dbg_hex:
        pha
        lsr
        lsr
        lsr
        lsr
        jsr dbg_nib
        sta zp_t0
        pla
        and #$0f
        jsr dbg_nib
        tax
        lda zp_t0
        rts
dbg_nib:
        cmp #10
        bcc @d
        sbc #9
        rts
@d:     adc #48
        rts
}
; ============================================================================
;  GAME LOGIC: input, enemy object pool, player, baubles, collisions, power-ups
; ============================================================================

; ---------------------------------------------------------------- random / score
rnd:    lda zp_rnd
        asl
        bcc +
        eor #$1d
+       sta zp_rnd
        rts

; addscore : A = BCD low byte (00-99), X = BCD high byte (hundreds/thousands)
addscore:
        sed
        clc
        adc score0
        sta score0
        txa
        adc score1
        sta score1
        lda #0
        adc score2
        sta score2
        cld
        lda hudflag
        ora #1
        sta hudflag
        rts

; ---------------------------------------------------------------- input
read_input:
        lda inp
        sta inp_old
        lda #$ff
        sta CIA1_PRA
        lda CIA1_PRA                    ; joystick port 2 (active low)
        eor #$ff
        and #$1f
        sta inp
        lda #$fd                        ; keyboard row 1: W A S
        sta CIA1_PRA
        lda CIA1_PRB
        eor #$ff
        sta zp_t0
        and #$02                        ; W
        beq +
        lda inp
        ora #1
        sta inp
+       lda zp_t0
        and #$20                        ; S
        beq +
        lda inp
        ora #2
        sta inp
+       lda zp_t0
        and #$04                        ; A
        beq +
        lda inp
        ora #4
        sta inp
+       lda #$fb                        ; row 2: D
        sta CIA1_PRA
        lda CIA1_PRB
        and #$04
        bne +
        lda inp
        ora #8
        sta inp
+       lda #$7f                        ; row 7: SPACE
        sta CIA1_PRA
        lda CIA1_PRB
        and #$10
        bne +
        lda inp
        ora #$10
        sta inp
+       lda #$fe                        ; row 0: RETURN
        sta CIA1_PRA
        lda CIA1_PRB
        and #$02
        bne +
        lda inp
        ora #$20
        sta inp
+       lda #$ff
        sta CIA1_PRA
!ifdef AUTOPLAY {
        ; test build only: a robot plays for us (holds fire, sweeps left and right, bobs up and down)
        lda zp_frame
        and #$1f
        bne @ap1
        jsr rnd
        sta cheat
@ap1:   lda #$10
        sta inp
        lda zp_frame
        and #64
        beq @apr
        lda #4
        jmp @apv
@apr:   lda #8
@apv:   ora inp
        sta inp
        lda cheat
        and #3
        ora inp
        sta inp
}
        rts

; ---------------------------------------------------------------- object tables
; index:      0   EB  LI  BR  TI  AN  CA  FL  FS  ST  OR  PU  EX
t_flags: !byte 0, 19, 19, 19, 22, 19,  3,  3, 19, 19, 30, 16,  0
t_blk:   !byte 0, SP_EB0, SP_LI0, SP_BR0, SP_TI0, SP_AN0, SP_CANE_R, SP_FS, SP_ST0, SP_ST0, SP_OR0, SP_GI0, SP_EXPL0
t_hw:    !byte 0,  4,  2,  8, 12,  4,  4,  6,  5,  5, 10,  5,  0
t_hh:    !byte 0,  8,  4,  8,  4,  8,  9,  3,  7,  7, 18,  8,  0
t_cxo:   !byte 0,  6,  6,  6, 12,  6,  6,  6,  6,  6, 12,  6,  6
t_cyo:   !byte 0, 10, 10, 10, 10, 10, 10, 10, 10, 10, 21, 10, 10
t_pts:   !byte 0,$10,$05,$30,  0,$30,$20,$20,$25,$15,  0,  0,  0
t_col:   !byte 0,  2,  7,  5,  3,  5,  1,  7,  3,  7,  4,  3,  8
ball_cols: !byte 2,7,3,4,1,10,14,8

; ---------------------------------------------------------------- pool management
clear_pool:
        lda #0
        ldx #NOBJ-1
-       sta o_type,x
        dex
        bpl -
        sta zp_scnt
        sta b_act
        sta b_act+1
        sta b_act+2
        rts

; spawn : A = type.  Parameters in sp_xl/sp_xh (hardware x), sp_y, sp_dx, sp_dy, sp_t1, sp_t2, sp_col
; Returns carry set if the pool is full.  Clobbers A,X,Y,zp_t0-t3,zp_t7.
spawn:
        sta zp_t7
        ldx #NOBJ-1
-       lda o_type,x
        beq @found
        dex
        bpl -
        sec
        rts
@found: lda zp_t7
        sta o_type,x
        lda sp_xl
        sta zp_t0
        lda sp_xh
        sta zp_t1
        asl zp_t0
        rol zp_t1
        asl zp_t0
        rol zp_t1
        asl zp_t0
        rol zp_t1
        lda zp_t0
        sta o_xl,x
        lda zp_t1
        sta o_xh,x
        lda sp_y
        sta zp_t0
        lda #0
        sta zp_t1
        asl zp_t0
        rol zp_t1
        asl zp_t0
        rol zp_t1
        asl zp_t0
        rol zp_t1
        lda zp_t0
        sta o_yl,x
        lda zp_t1
        sta o_yh,x
        lda sp_dx
        sta o_dx,x
        lda sp_dy
        sta o_dy,x
        lda sp_t1
        sta o_t1,x
        lda sp_t2
        sta o_t2,x
        lda sp_col
        bne +
        ldy zp_t7
        lda t_col,y
+       sta o_col,x
        jsr obj_calc
        clc
        rts

; obj_calc : X = object.  Works out screen position, centre and sprite block.
obj_calc:
        lda o_xl,x
        sta zp_t0
        lda o_xh,x
        sta zp_t1
        lsr zp_t1
        ror zp_t0
        lsr zp_t1
        ror zp_t0
        lsr zp_t1
        ror zp_t0
        lda zp_t0
        sta o_sxl,x
        lda zp_t1
        sta o_sxh,x
        lsr zp_t1                       ; cx = sx / 2 + centre offset
        ror zp_t0
        ldy o_type,x
        lda zp_t0
        clc
        adc t_cxo,y
        sta o_cx,x
        lda o_yl,x
        lsr
        lsr
        lsr
        sta zp_t2
        lda o_yh,x
        asl
        asl
        asl
        asl
        asl
        ora zp_t2
        sta o_sy,x
        clc
        adc t_cyo,y
        sta o_cy,x
        lda t_blk,y
        sta zp_t2
        cpy #T_EX
        beq @ex
        lda t_flags,y
        and #16
        beq @noanim
        lda zp_frame
        lsr
        lsr
        lsr
        and #1
        clc
        adc zp_t2
        sta zp_t2
@noanim:
        cpy #T_CA
        bne @st
        lda o_dx,x
        bpl @st
        inc zp_t2                       ; left-leaning cane
@st:    lda zp_t2
        sta o_ptr,x
        rts
@ex:    lda o_t1,x
        lsr
        lsr
        cmp #4
        bcc +
        lda #3
+       clc
        adc zp_t2
        sta o_ptr,x
        rts

; ---------------------------------------------------------------- object update
objects_update:
        ldx #NOBJ-1
@lp:    stx zp_t6
        lda o_type,x
        bne +
        jmp @next
+       ; ---- move (16 bit, signed 1/8 pixel velocities)
        ldy #0
        lda o_dx,x
        bpl +
        dey
+       clc
        adc o_xl,x
        sta o_xl,x
        tya
        adc o_xh,x
        sta o_xh,x
        ldy #0
        lda o_dy,x
        bpl +
        dey
+       clc
        adc o_yl,x
        sta o_yl,x
        tya
        adc o_yh,x
        sta o_yh,x
        ; ---- bounds: x16 = px*8 (kill if negative or px > 344), y16 = py*8 (kill if py >= 232)
        lda o_xh,x
        bmi @kill
        cmp #11
        bcs @kill
        lda o_yh,x
        bmi @kill
        cmp #7
        bcc @inb
        bne @kill
        lda o_yl,x
        cmp #$40
        bcs @kill
@inb:   jsr obj_behave
        ldx zp_t6
        lda o_type,x
        beq @next
        jsr obj_calc
@next:  ldx zp_t6
        dex
        bpl @lp
        rts
@kill:  ldx zp_t6
        lda #0
        sta o_type,x
        jmp @next

; obj_behave : X = object, type specific behaviour
obj_behave:
        lda o_type,x
        cmp #T_EX
        bne +
        jmp @ex
+
        cmp #T_BR
        bne +
        jmp @br
+
        cmp #T_TI
        bne +
        jmp @ti
+
        cmp #T_AN
        bne +
        jmp @an
+
        cmp #T_CA
        bne +
        jmp @ca
+
        cmp #T_FL
        bne +
        jmp @fl
+
        cmp #T_FS
        bne +
        jmp @fs
+
        cmp #T_OR
        bne +
        jmp @or
+
        rts
@ex:    inc o_t1,x
        lda o_t1,x
        cmp #16
        bcc @r
        lda #0
        sta o_type,x
@r:     rts
@br:    lda o_t1,x                      ; branches wobble from side to side
        lsr
        and #31
        tay
        lda sine32,y
        sta o_dx,x
        inc o_t1,x
        rts
@ti:    lda o_t1,x                      ; tinsel snakes up and down as it sweeps
        and #31
        tay
        lda sine32,y
        sta o_dy,x
        inc o_t1,x
        rts
@an:    inc o_t1,x                      ; angry bauble: re-aims at the elf every 16 frames
        lda o_t1,x
        and #15
        bne @an2
        lda o_cx,x
        sta zp_t0
        lda o_cy,x
        sta zp_t1
        lda #0
        jsr aim_calc
        ldx zp_t6
        lda sp_dx
        sta o_dx,x
        lda sp_dy
        sta o_dy,x
@an2:   dec o_t2,x
        bne @r
        jmp kill_quiet
@ca:    lda o_sxh,x                     ; candy cane bounces off the side walls
        bne @car
        lda o_sxl,x
        cmp #30
        bcs @r
        lda o_dx,x
        bpl @r
        jmp @flip
@car:   lda o_sxl,x
        cmp #<296
        bcc @r
        lda o_dx,x
        bmi @r
@flip:  eor #$ff
        clc
        adc #1
        sta o_dx,x
        rts
@fl:    lda o_sy,x                      ; fairy lights explode into a ring
        cmp #150
        bcs @fl2
        rts
@fl2:   jmp light_ring
@or:    lda o_sy,x
        cmp #160
        bcs @fl2
        rts
@fs:    dec o_t2,x                      ; flying star: wanders, bounces, eventually fizzles
        beq kill_quiet
        lda o_t2,x
        and #31
        bne @fs2
        jsr rnd
        and #15
        tay
        lda dir_slow_x,y
        sta o_dx,x
        lda dir_slow_y,y
        bpl +
        eor #$ff
        clc
        adc #1                          ; keep it drifting downwards
+       sta o_dy,x
@fs2:   jmp @ca

kill_quiet:
        ldx zp_t6
        lda #0
        sta o_type,x
        rts

; light_ring : object in zp_t6 bursts into 8 fairy lights
light_ring:
        ldx zp_t6
        lda o_sxl,x
        sta sp_xl
        lda o_sxh,x
        sta sp_xh
        lda o_sy,x
        sta sp_y
        lda #0
        sta o_type,x
        sta ac_j
@lr:    lda ac_j
        asl
        tay
        lda dir_slow_x,y
        sta sp_dx
        lda dir_slow_y,y
        sta sp_dy
        lda #0
        sta sp_t1
        sta sp_t2
        sta sp_col
        lda #T_LI
        jsr spawn
        inc ac_j
        lda ac_j
        cmp #8
        bne @lr
        lda #SFX_LIGHT
        jsr sfx_play
        rts

; aim_calc : shooter centre in zp_t0 (cx) / zp_t1 (cy); A = 0 slow, 1 fast.
; Result: sp_dx, sp_dy pointing at the elf.
aim_calc:
        beq +
        lda #17
+       sta zp_t5
        lda pcx
        sec
        sbc zp_t0
        ldy #0
        bcs +
        eor #$ff
        clc
        adc #1
        ldy #1
+       sta zp_t2                       ; |dx| in cx units (= pixels/2)
        sty aim_sx
        lda pcy
        sec
        sbc zp_t1
        ldy #0
        bcs +
        eor #$ff
        clc
        adc #1
        ldy #1
+       lsr                             ; pixels/2
        sta zp_t3                       ; |dy|
        sty aim_sy
        lda zp_t2                       ; big / small
        cmp zp_t3
        bcs +
        ; dy larger
        lda zp_t3
        sta zp_t0                       ; big
        lda zp_t2
        sta zp_t1                       ; small
        ldy #1
        jmp @div
+       lda zp_t2
        sta zp_t0
        lda zp_t3
        sta zp_t1
        ldy #0
@div:   sty zp_t4                       ; 0: x major, 1: y major
        lda zp_t0
        bne +
        lda #0                          ; degenerate: straight down
        sta sp_dx
        ldx zp_t5
        lda aim_slow+16,x
        sta sp_dy
        rts
+       lda zp_t1
        sta d_l
        lda #0
        sta d_h
        asl d_l
        rol d_h
        asl d_l
        rol d_h
        asl d_l
        rol d_h
        asl d_l
        rol d_h
        ldy #0
@dl:    lda d_l
        sec
        sbc zp_t0
        tax
        lda d_h
        sbc #0
        bcc @dd
        sta d_h
        stx d_l
        iny
        cpy #16
        bcc @dl
@dd:    ldx zp_t5                       ; y = ratio 0..16
        txa
        clc
        adc #16
        tax
        lda aim_slow,x                  ; major component
        sta zp_t2
        txa
        sec
        sbc #16
        sta zp_t5
        tya
        clc
        adc zp_t5
        tax
        lda aim_slow,x                  ; minor component
        sta zp_t3
        lda zp_t4
        bne @ymaj
        lda zp_t2
        ldx zp_t3
        jmp @sg
@ymaj:  lda zp_t3
        ldx zp_t2
@sg:    ; A = |dx|, X = |dy|
        ldy aim_sx
        beq +
        eor #$ff
        clc
        adc #1
+       sta sp_dx
        txa
        ldy aim_sy
        beq +
        eor #$ff
        clc
        adc #1
+       sta sp_dy
        rts

; ---------------------------------------------------------------- collision helper
; hit_test : zp_t0/t1 = cx,cy of A ; zp_t2/t3 = cx,cy of B ; zp_t4/t5 = summed half sizes.
; Carry set = overlap.
hit_test:
        lda zp_t0
        sec
        sbc zp_t2
        bcs +
        eor #$ff
        adc #1
+       cmp zp_t4
        bcs @no
        lda zp_t1
        sec
        sbc zp_t3
        bcs +
        eor #$ff
        adc #1
+       cmp zp_t5
        bcs @no
        sec
        rts
@no:    clc
        rts

; ---------------------------------------------------------------- the elf
player_update:
        lda pinv
        beq +
        dec pinv
+       lda zp_frame
        and #3
        bne +
        lda golden
        beq +
        dec golden
        bne +
        lda hudflag
        ora #4
        sta hudflag
+       lda pcool
        beq +
        dec pcool
+       lda pstate
        beq @alive
        cmp #1
        beq @dying
        ; waiting to respawn
        inc ptimer
        lda ptimer
        cmp #90
        bcc @rts
        lda lives
        beq @rts                        ; game over is handled by the state machine
        lda #0
        sta pstate
        lda #<172
        sta px_l
        lda #0
        sta px_h
        lda #PLY_MAXY
        sta py
        lda #150
        sta pinv
        lda weapon
        beq +
        dec weapon
+       lda #0
        sta golden
        lda hudflag
        ora #4
        sta hudflag
@rts:   rts
@dying: inc ptimer
        lda ptimer
        cmp #32
        bcc @rts
        lda #2
        sta pstate
        rts

@alive: lda inp
        and #4                          ; left
        beq @nl
        lda px_l
        sec
        sbc #3
        sta px_l
        lda px_h
        sbc #0
        sta px_h
@nl:    lda inp
        and #8                          ; right
        beq @nr
        lda px_l
        clc
        adc #3
        sta px_l
        lda px_h
        adc #0
        sta px_h
@nr:    lda px_h                        ; clamp x to 24..320
        bmi @lo
        bne @hi
        lda px_l
        cmp #PLY_MINX
        bcs @xok
@lo:    lda #PLY_MINX
        sta px_l
        lda #0
        sta px_h
        jmp @xok
@hi:    lda px_l
        cmp #<PLY_MAXX
        bcc @xok
        lda #<PLY_MAXX
        sta px_l
        lda #1
        sta px_h
@xok:   lda inp
        and #1                          ; up
        beq @nu
        lda py
        sec
        sbc #3
        sta py
@nu:    lda inp
        and #2                          ; down
        beq @nd
        lda py
        clc
        adc #3
        sta py
@nd:    lda py
        cmp #PLY_MINY
        bcs +
        lda #PLY_MINY
        sta py
+       lda py
        cmp #PLY_MAXY+1
        bcc +
        lda #PLY_MAXY
        sta py
+       lda inp
        and #$0f
        beq +
        inc panim
+       ; centre point for collisions
        lda px_l
        clc
        adc #12
        sta zp_t0
        lda px_h
        adc #0
        lsr
        ror zp_t0
        lda zp_t0
        sta pcx
        lda py
        clc
        adc #10
        sta pcy
        ; fire
        lda inp
        and #$10
        beq @nofire
        lda pcool
        bne @nofire
        jsr fire_baubles
@nofire:
        rts

; fire_baubles : launch 1-3 baubles depending on weapon level, if enough slots are free
fire_baubles:
        ldx #0
        ldy #0                          ; y = free slots
@cnt:   lda b_act,x
        bne +
        iny
+       inx
        cpx #3
        bne @cnt
        lda weapon
        beq @one
        cmp #1
        beq @two
        cpy #3                          ; level 2/3: three shots
        bcc @none
        ldx #0
        lda #$fe                        ; dx = -2
        jsr @put
        ldx #1
        lda #0
        jsr @put
        ldx #2
        lda #2
        jsr @put
        jmp @done
@two:   cpy #2
        bcc @none
        ldx #0
        lda #0
        sta zp_t0
        lda #<-7
        jsr @putx
        ldx #1
        lda #7
        jsr @putx
        jmp @done
@one:   cpy #1
        bcc @none
        ldx #0
        lda #0
        jsr @put
@done:  lda #8
        ldy golden
        beq +
        lda #6
+       sta pcool
        lda #SFX_SHOOT
        jsr sfx_play
@none:  rts
; .put : X = bauble slot (first free ones in order), A = dx   (slot search)
@put:   sta zp_t1
        jsr @slot
        lda zp_t1
        sta b_dx,x
        lda px_l
        sta b_xl,x
        lda px_h
        sta b_xh,x
        jmp @init
@putx:  sta zp_t1                       ; x offset in A (signed), dx = 0
        jsr @slot
        lda #0
        sta b_dx,x
        lda zp_t1
        bpl +
        lda px_l
        clc
        adc zp_t1
        sta b_xl,x
        lda px_h
        adc #$ff
        sta b_xh,x
        jmp @init
+       lda px_l
        clc
        adc zp_t1
        sta b_xl,x
        lda px_h
        adc #0
        sta b_xh,x
@init:  lda py
        sec
        sbc #8
        sta b_y,x
        lda #1
        sta b_act,x
        lda golden
        beq +
        lda #1
+       sta b_gold,x
        rts
@slot:  ldx #0                          ; find a free slot
-       lda b_act,x
        beq +
        inx
        cpx #3
        bne -
        ldx #0
+       rts

; ---------------------------------------------------------------- bauble flight and hits
bullets_update:
        ldx #2
@b:     stx ci_b
        lda b_act,x
        bne +
        jmp @nb
+       lda b_y,x
        sec
        sbc #6
        sta b_y,x
        cmp #44
        bcs +
        jmp @die
+       lda b_dx,x                      ; x += dx (signed)
        ldy #0
        cmp #0
        bpl +
        dey
+       clc
        adc b_xl,x
        sta b_xl,x
        tya
        adc b_xh,x
        sta b_xh,x
        bpl +
        jmp @die
+
        ; bauble centre
        lda b_xl,x
        clc
        adc #12
        sta zp_t0
        lda b_xh,x
        adc #0
        lsr
        ror zp_t0
        lda zp_t0
        sta hit_x
        lda b_y,x
        clc
        adc #10
        sta hit_y
        ; ---- against the tree: look the silhouette up by screen row
        sec
        sbc #SPR_Y0
        bcc @objs
        lsr
        lsr
        lsr
        tay
        lda tree_hw,y
        beq @objs
        sta zp_t5
        lda hit_x
        sec
        sbc #TREE_CXC
        bcs +
        eor #$ff
        adc #1
+       cmp zp_t5
        bcs @objs
        jsr tree_hit
        ldx ci_b
        lda b_gold,x
        bne @objs                       ; golden baubles punch straight through
        jmp @die
        ; ---- against dangerous decorations
@objs:  ldy #NOBJ-1
@o:     sty ci_o
        lda o_type,y
        beq @no
        tax
        lda t_flags,x
        and #1
        beq @no
        lda hit_x
        sta zp_t0
        lda hit_y
        sta zp_t1
        lda o_cx,y
        sta zp_t2
        lda o_cy,y
        sta zp_t3
        lda t_hw,x
        clc
        adc #4
        sta zp_t4
        lda t_hh,x
        clc
        adc #7
        sta zp_t5
        jsr hit_test
        bcc @no
        ldx ci_o
        stx zp_t6
        jsr kill_obj
        ldx ci_b
        lda b_gold,x
        bne @no
        jmp @die
@no:    ldy ci_o
        dey
        bpl @o
        ldx ci_b
        jmp @nb
@die:   ldx ci_b
        lda #0
        sta b_act,x
@nb:    ldx ci_b
        dex
        bmi @fin
        jmp @b
@fin:   rts

; kill_obj : zp_t6 = object.  Scores, leaves an explosion behind.
kill_obj:
        ldx zp_t6
        lda o_type,x
        tay
        lda t_pts,y
        beq +
        ldx #0
        jsr addscore
        ldx zp_t6
+       lda o_sxl,x
        sta sp_xl
        lda o_sxh,x
        sta sp_xh
        lda o_sy,x
        sta sp_y
        lda #0
        sta o_type,x
        sta sp_dx
        sta sp_dy
        sta sp_t1
        sta sp_t2
        lda #8
        sta sp_col
        lda #T_EX
        jsr spawn
        lda #SFX_EXPL
        jsr sfx_play
        rts

; tree_hit : a bauble hit the tree at hit_x/hit_y
tree_hit:
        ldx ci_b
        lda #1
        ldy b_gold,x
        beq +
        lda #3
+       ldy weapon
        cpy #3
        bcc +
        clc
        adc #1                          ; explosive baubles do extra damage
+       sta zp_t0
        lda bhp
        sec
        sbc zp_t0
        bcs +
        lda #0
+       sta bhp
        lda hudflag
        ora #8
        sta hudflag
        lda #5
        ldx #0
        jsr addscore
        lda shake
        cmp #4
        bcs +
        lda #4
        sta shake
+       lda #2
        sta bflash
        lda #SFX_HIT
        jsr sfx_play
        ldx ci_b
        lda weapon
        cmp #3
        bcc @out
        ; explosive: little blast that also wipes out nearby decorations
        lda b_xl,x
        sta sp_xl
        lda b_xh,x
        sta sp_xh
        lda b_y,x
        sta sp_y
        lda #0
        sta sp_dx
        sta sp_dy
        sta sp_t1
        sta sp_t2
        lda #8
        sta sp_col
        lda #T_EX
        jsr spawn
        ldy #NOBJ-1
@n:     sty ci_o
        lda o_type,y
        beq @nn
        tax
        lda t_flags,x
        and #1
        beq @nn
        lda o_cx,y
        sec
        sbc hit_x
        bcs +
        eor #$ff
        adc #1
+       cmp #16
        bcs @nn
        lda o_cy,y
        sec
        sbc hit_y
        bcs +
        eor #$ff
        adc #1
+       cmp #24
        bcs @nn
        ldx ci_o
        stx zp_t6
        jsr kill_obj
@nn:    ldy ci_o
        dey
        bpl @n
@out:   rts

; ---------------------------------------------------------------- the elf meets something nasty
player_collide:
        lda pstate
        beq +
        rts
+       ldy #NOBJ-1
@c:     sty ci_o
        lda o_type,y
        beq @nc
        tax
        lda t_flags,x
        and #2
        bne @harm
        cpx #T_PU
        bne @nc
        ; power-up: generous pick-up box
        lda #8
        sta zp_t4
        lda #14
        sta zp_t5
        jmp @test
@harm:  lda pinv
        bne @nc
        lda t_hw,x
        clc
        adc #3
        sta zp_t4
        lda t_hh,x
        clc
        adc #7
        sta zp_t5
@test:  lda pcx
        sta zp_t0
        lda pcy
        sta zp_t1
        lda o_cx,y
        sta zp_t2
        lda o_cy,y
        sta zp_t3
        jsr hit_test
        bcc @nc
        ldy ci_o
        lda o_type,y
        cmp #T_PU
        beq @pick
        jmp player_hurt
@pick:  jsr collect
@nc:    ldy ci_o
        dey
        bpl @c
        rts

; collect : Y = power-up object
collect:
        lda o_col,y
        sta zp_t0
        lda #0
        sta o_type,y
        lda zp_t0
        cmp #3
        beq @up
        cmp #7
        beq @gold
        cmp #13
        beq @life
        lda #0                          ; white gift: plain bonus points
        ldx #$05
        jsr addscore
        lda #SFX_BONUS
        jmp sfx_play
@up:    lda weapon
        cmp #3
        bcs +
        inc weapon
+       lda #$50
        ldx #$02
        jsr addscore
        jmp @fx
@gold:  lda #200                        ; 200 x 4 frames = 16 seconds
        sta golden
        lda #0
        ldx #$05
        jsr addscore
        jmp @fx
@life:  lda lives
        cmp #5
        bcs +
        inc lives
+       lda #0
        ldx #$01
        jsr addscore
@fx:    lda hudflag
        ora #6
        sta hudflag
        lda #SFX_POWER
        jmp sfx_play

; player_hurt : boom.
player_hurt:
        !ifdef GODMODE {
        rts
        }
        lda #1
        sta pstate
        lda #0
        sta ptimer
        sta golden
        dec lives
        lda hudflag
        ora #6
        sta hudflag
        lda #20
        sta shake
        lda #SFX_PHURT
        jsr sfx_play
        ; clear the screen of anything harmful so respawning is fair
        ldx #NOBJ-1
-       lda o_type,x
        beq +
        tay
        lda t_flags,y
        and #2
        beq +
        lda #0
        sta o_type,x
+       dex
        bpl -
        rts
; ============================================================================
;  THE BOSS: phases, attack patterns, power-up drops, tree animation, HUD, text
; ============================================================================

; ---------------------------------------------------------------- phase handling
; boss hit points -> phase:  >160 : 1   >80 : 2   >30 : 3   else 4 (final)
boss_update:
        lda bhp
        cmp #161
        bcs @p1
        cmp #81
        bcs @p2
        cmp #31
        bcs @p3
        lda #4
        jmp @set
@p1:    lda #1
        jmp @set
@p2:    lda #2
        jmp @set
@p3:    lda #3
@set:   cmp bphase
        beq @same
        jsr phase_change
@same:  lda batk
        bne @run
        lda btimer
        beq @choose
        dec btimer
        jmp @drops
@choose:
        jsr rnd
        and #7
        sta zp_t0
        lda bphase
        sec
        sbc #1
        asl
        asl
        asl
        clc
        adc zp_t0
        tax
        lda atk_list,x
        sta batk
        tax
        lda atk_cnt,x
        sta bacnt
        lda #1
        sta bastep
        jmp @drops
@run:   jsr attack_run
@drops: ; a gift falls now and then
        lda zp_frame
        and #3
        bne @rts
        lda putimer
        beq @drop
        dec putimer
@rts:   rts
@drop:  lda #150                        ; next one in 150 x 4 frames = 12 seconds
        sta putimer
        jmp drop_gift

; phase_change : A = new phase
phase_change:
        sta bphase
        cmp #2
        bcc +
        lda #1
        sta spd                         ; faster projectiles from phase 2 on
+       lda #0
        sta batk
        lda #70
        sta btimer
        lda #30
        sta shake
        lda #10
        sta bflash
        lda #SFX_PHASE
        jsr sfx_play
        lda bphase
        jsr caption_show
        lda bphase
        cmp #3
        bne +
        jsr star_evil                   ; the star wakes up
+       jsr drop_gift
        rts

; star_evil : swap the star for the evil-faced version
star_evil:
        ldx #0
-       txa
        clc
        adc #CH_STAR_EVIL
        sta zp_t0
        txa
        lsr
        lsr
        tay                             ; row in block
        txa
        and #3
        sta zp_t1                       ; column in block
        tya
        asl
        asl
        asl
        sta zp_t2
        asl
        asl
        clc
        adc zp_t2                       ; row*40
        clc
        adc zp_t1
        tay
        lda zp_t0
        sta SCREEN+(STAR_TOP*40+STAR_LEFT),y
        inx
        cpx #16
        bne -
        rts

; drop_gift : a power-up falls from the tree
drop_gift:
        jsr rnd
        and #7
        tax
        lda gift_cols,x
        sta sp_col
        jsr rnd
        and #63
        clc
        adc #120
        sta sp_xl
        lda #0
        sta sp_xh
        sta sp_dx
        sta sp_t1
        sta sp_t2
        lda #105
        sta sp_y
        lda #8
        sta sp_dy
        lda #T_PU
        jsr spawn
        lda #SFX_DROP
        jsr sfx_play
        rts
; cyan = weapon up, yellow = golden bauble, green = extra life, white = bonus
gift_cols: !byte 3,3,3,7,7,13,1,3

; ---------------------------------------------------------------- attack scheduling
;               phase 1             phase 2             phase 3             final
atk_list: !byte 1,2,3,1,2,1,3,2,   4,5,6,1,3,4,5,6,   7,8,9,10,11,12,13,7,  4,6,7,9,10,11,12,13
;               id: 0  1  2  3  4  5  6  7  8   9  10 11 12 13
atk_cnt:  !byte    0, 3, 1, 1, 2, 1, 3, 5, 1, 24,  1, 1, 1, 1
atk_gap:  !byte   70,70,70,70, 55,55,55, 45,45, 45, 45, 30,30,30      ; unused ids are padding
wave_xl:  !byte 40,96,152,208,8,64
wave_xh:  !byte 0,0,0,0,1,1

atk_done:
        lda #0
        sta batk
        lda bphase
        tax
        lda phase_gap,x
        sta btimer
        lda pstate                      ; reward for surviving an attack
        bne +
        lda #$25
        ldx #0
        jsr addscore
+       rts
phase_gap: !byte 0,70,55,45,30

attack_run:
        lda batk
        asl
        tax
        lda atk_jt-2,x
        sta zp_p0
        lda atk_jt-1,x
        sta zp_p0+1
        jmp (zp_p0)

atk_jt: !word a_drop, a_lights, a_branch, a_spray, a_tinsel, a_wave, a_stars
        !word a_orb, a_spiral, a_canes, a_angry, a_flystar, a_string

sp_clear:
        lda #0
        sta sp_dx
        sta sp_dy
        sta sp_t1
        sta sp_t2
        sta sp_col
        rts

; dirvec : A = direction 0..15 (0 = down, 4 = right, 8 = up, 12 = left) -> sp_dx/sp_dy at current speed class
dirvec: sta zp_t0
        lda spd
        asl
        asl
        asl
        asl
        asl
        clc
        adc zp_t0
        tay
        lda dir_slow_x,y
        sta sp_dx
        lda dir_slow_x+16,y
        sta sp_dy
        rts

ball_col:
        jsr rnd
        and #7
        tax
        lda ball_cols,x
        sta sp_col
        rts

; 1: a few baubles drop one after another
a_drop: dec bastep
        bne @r
        lda #18
        sta bastep
        jsr sp_clear
        jsr rnd
        and #127
        clc
        adc #120
        sta sp_xl
        lda #0
        sta sp_xh
        lda #112
        sta sp_y
        lda spd
        asl
        asl
        clc
        adc spd
        adc #8                          ; 8 (slow) or 13 (fast)
        sta sp_dy
        jsr rnd
        and #7
        sec
        sbc #4
        sta sp_dx
        jsr ball_col
        lda #T_EB
        jsr spawn
        lda #SFX_DROP
        jsr sfx_play
        dec bacnt
        bne @r
        jmp atk_done
@r:     rts

; 2: burst of fairy lights
a_lights:
        lda #172
        sta sp_xl
        lda #0
        sta sp_xh
        lda #125
        sta sp_y
        ldx #0
@l:     stx ac_i
        txa
        clc
        adc #14
        and #15
        jsr dirvec
        lda #0
        sta sp_t1
        sta sp_t2
        sta sp_col
        lda #T_LI
        jsr spawn
        ldx ac_i
        inx
        cpx #5
        bne @l
        lda #SFX_LIGHT
        jsr sfx_play
        jmp atk_done

; 3: a branch snaps off
a_branch:
        jsr sp_clear
        jsr rnd
        and #63
        clc
        adc #140
        sta sp_xl
        lda #0
        sta sp_xh
        lda #120
        sta sp_y
        lda spd
        asl
        asl
        clc
        adc #10
        sta sp_dy
        jsr rnd
        sta sp_t1
        lda #T_BR
        jsr spawn
        lda #SFX_DROP
        jsr sfx_play
        jmp atk_done

; 4: fan of fast baubles in many directions
a_spray:
        dec bastep
        bne @r
        lda #22
        sta bastep
        ldx #0
@l:     stx ac_i
        txa
        clc
        adc #13
        and #15
        jsr dirvec
        lda #0
        sta sp_t1
        sta sp_t2
        jsr ball_col
        lda #172
        sta sp_xl
        lda #0
        sta sp_xh
        lda #118
        sta sp_y
        lda #T_EB
        jsr spawn
        ldx ac_i
        inx
        cpx #7
        bne @l
        lda #SFX_LIGHT
        jsr sfx_play
        dec bacnt
        bne @r
        jmp atk_done
@r:     rts

; 5: tinsel sweeps across the screen
a_tinsel:
        jsr sp_clear
        jsr rnd
        and #63
        clc
        adc #135
        sta sp_y
        jsr rnd
        and #1
        bne @right
        lda #4
        sta sp_xl
        lda #0
        sta sp_xh
        lda #20
        sta sp_dx
        jmp @go
@right: lda #74
        sta sp_xl
        lda #1
        sta sp_xh
        lda #<-20
        sta sp_dx
@go:    lda #T_TI
        jsr spawn
        lda #SFX_TINS
        jsr sfx_play
        jmp atk_done

; 6: waves of falling ornaments, always one gap to slip through
a_wave: dec bastep
        bne @r
        lda #28
        sta bastep
        jsr rnd
        and #7
        cmp #6
        bcc +
        lda #2
+       sta ac_j                        ; gap column
        ldx #0
@l:     stx ac_i
        cpx ac_j
        beq @skip
        jsr sp_clear
        lda wave_xl,x
        sta sp_xl
        lda wave_xh,x
        sta sp_xh
        lda #100
        sta sp_y
        lda #12
        sta sp_dy
        jsr ball_col
        lda #T_EB
        jsr spawn
@skip:  ldx ac_i
        inx
        cpx #6
        bne @l
        lda #SFX_DROP
        jsr sfx_play
        dec bacnt
        bne @r
        jmp atk_done
@r:     rts

; 7: the star fires aimed star shots
a_stars:
        dec bastep
        bne @r
        lda #12
        sta bastep
        lda #92
        sta zp_t0
        lda #84
        sta zp_t1
        lda #1
        jsr aim_calc
        lda #172
        sta sp_xl
        lda #0
        sta sp_xh
        lda #76
        sta sp_y
        lda #0
        sta sp_t1
        sta sp_t2
        lda #7
        sta sp_col
        lda #T_ST
        jsr spawn
        lda #SFX_STAR
        jsr sfx_play
        dec bacnt
        bne @r
        jmp atk_done
@r:     rts

; 8: a big ball of evil energy
a_orb:  jsr sp_clear
        lda #160
        sta sp_xl
        lda #0
        sta sp_xh
        lda #70
        sta sp_y
        lda #9
        sta sp_dy
        lda pcx
        cmp #92
        lda #3
        bcs +
        lda #<-3
+       sta sp_dx
        lda #T_OR
        jsr spawn
        lda #SFX_ORB
        jsr sfx_play
        jmp atk_done

; 9: spinning spiral of baubles
a_spiral:
        dec bastep
        bne @r
        lda #3
        sta bastep
        lda bacnt
        asl
        clc
        adc bacnt                       ; *3 -> rotating direction
        and #15
        jsr dirvec
        lda #0
        sta sp_t1
        sta sp_t2
        jsr ball_col
        lda #172
        sta sp_xl
        lda #0
        sta sp_xh
        lda #120
        sta sp_y
        lda #T_EB
        jsr spawn
        lda bacnt
        and #3
        bne +
        lda #SFX_STAR
        jsr sfx_play
+       dec bacnt
        bne @r
        jmp atk_done
@r:     rts

; 10: killer candy canes zig-zag in from the top corners
a_canes:
        jsr sp_clear
        lda #30
        sta sp_xl
        lda #0
        sta sp_xh
        lda #66
        sta sp_y
        lda #14
        sta sp_dx
        lda #9
        sta sp_dy
        lda #T_CA
        jsr spawn
        lda #40
        sta sp_xl
        lda #1
        sta sp_xh
        lda #66
        sta sp_y
        lda #<-14
        sta sp_dx
        lda #T_CA
        jsr spawn
        lda #SFX_TINS
        jsr sfx_play
        jmp atk_done

; 11: an angry bauble that hunts the elf
a_angry:
        jsr sp_clear
        lda #172
        sta sp_xl
        lda #0
        sta sp_xh
        lda #125
        sta sp_y
        lda #8
        sta sp_dy
        lda #255
        sta sp_t2
        lda #T_AN
        jsr spawn
        lda #SFX_ORB
        jsr sfx_play
        jmp atk_done

; 12: a flying star flutters about
a_flystar:
        jsr sp_clear
        jsr rnd
        and #127
        clc
        adc #100
        sta sp_xl
        lda #0
        sta sp_xh
        lda #68
        sta sp_y
        lda #6
        sta sp_dy
        lda #200
        sta sp_t2
        lda #3
        sta sp_col
        lda #T_FS
        jsr spawn
        lda #SFX_STAR
        jsr sfx_play
        jmp atk_done

; 13: a string of fairy lights that explodes
a_string:
        jsr sp_clear
        jsr rnd
        and #127
        clc
        adc #90
        sta sp_xl
        lda #0
        sta sp_xh
        lda #104
        sta sp_y
        lda #12
        sta sp_dy
        lda #T_FL
        jsr spawn
        lda #SFX_DROP
        jsr sfx_play
        jmp atk_done

; ============================================================================
;  TREE ANIMATION  (runs every frame on title and game screens)
; ============================================================================
light_cols: !byte 15,9,10,11,15,12,9,13           ; 8 + colour (multicolour cells): y,w,r,c,y,p,w,lg
            ; (values are 8+7, 8+1, 8+2, 8+3, 8+7, 8+4, 8+1, 8+5)
star_cols_n: !byte 7,1,7,7
star_cols_e: !byte 2,1,7,2

tree_anim:
        inc tanim
        ; ---- baubles wobble
        lda tanim
        and #15
        bne @nb
        lda tanim
        lsr
        lsr
        lsr
        lsr
        and #1
        asl
        asl
        asl
        tax
        ldy #0
-       lda bauble_frames,x
        sta CHARSET+CH_BAUBLE*8,y
        inx
        iny
        cpy #8
        bne -
@nb:    ; ---- tinsel shimmers
        lda tanim
        and #7
        bne @nt
        lda tanim
        lsr
        lsr
        lsr
        and #3
        asl
        asl
        asl
        tax
        ldy #0
-       lda tinsel_frames,x
        sta CHARSET+CH_TINSEL*8,y
        inx
        iny
        cpy #8
        bne -
@nt:    ; ---- fairy lights flash
        lda tanim
        and #3
        bne @nl
        ldy #LIGHT_COUNT-1
@ll:    sty zp_t0
        tya
        asl
        clc
        adc tanim
        lsr
        lsr
        and #7
        tax
        lda light_cols,x
        sta zp_t1
        lda light_lo,y
        sta zp_p0
        lda light_hi,y
        sta zp_p0+1
        lda zp_t1
        ldy #0
        sta (zp_p0),y
        ldy zp_t0
        dey
        bpl @ll
@nl:    ; ---- the star pulses
        lda tanim
        and #3
        bne @ns
        lda tanim
        lsr
        lsr
        and #3
        tax
        lda bphase
        cmp #3
        bcs @evil
        lda star_cols_n,x
        jmp @sf
@evil:  lda star_cols_e,x
@sf:    jsr star_fill
@ns:    ; ---- the eyes follow the elf
        lda pcx
        ldx #1
        cmp #76
        bcs +
        ldx #0
+       cmp #108
        bcc +
        ldx #2
+       txa
        clc
        adc #CH_EYE_L
        sta SCREEN+10*40+16
        txa
        clc
        adc #CH_EYE_R
        sta SCREEN+10*40+23
        ldx #8+7
        lda bphase
        cmp #3
        bcc +
        ldx #8+2                        ; red eyes once the star is awake
+       stx COLRAM+10*40+16
        stx COLRAM+10*40+23
        ; ---- teeth chatter
        lda tanim
        and #8
        beq +
        lda #CH_TEETH_A
        ldx #CH_TEETH_B
        jmp @teeth
+       lda #CH_TEETH_B
        ldx #CH_TEETH_A
@teeth: sta SCREEN+12*40+18
        stx SCREEN+12*40+19
        sta SCREEN+12*40+20
        stx SCREEN+12*40+21
        ; ---- tree colours: hit flash / final phase flicker
        lda bflash
        beq @norm
        dec bflash
        lda #1
        sta BGCOL1
        lda #7
        sta BGCOL2
        rts
@norm:  lda bphase
        cmp #4
        bne @plain
        lda tanim
        and #4
        beq @plain
        lda #2
        sta BGCOL1
        lda #10
        sta BGCOL2
        rts
@plain: lda #5
        sta BGCOL1
        lda #13
        sta BGCOL2
        rts

star_fill:
        sta COLRAM+STAR_TOP*40+STAR_LEFT
        sta COLRAM+STAR_TOP*40+STAR_LEFT+1
        sta COLRAM+STAR_TOP*40+STAR_LEFT+2
        sta COLRAM+STAR_TOP*40+STAR_LEFT+3
        sta COLRAM+(STAR_TOP+1)*40+STAR_LEFT
        sta COLRAM+(STAR_TOP+1)*40+STAR_LEFT+1
        sta COLRAM+(STAR_TOP+1)*40+STAR_LEFT+2
        sta COLRAM+(STAR_TOP+1)*40+STAR_LEFT+3
        sta COLRAM+(STAR_TOP+2)*40+STAR_LEFT
        sta COLRAM+(STAR_TOP+2)*40+STAR_LEFT+1
        sta COLRAM+(STAR_TOP+2)*40+STAR_LEFT+2
        sta COLRAM+(STAR_TOP+2)*40+STAR_LEFT+3
        sta COLRAM+(STAR_TOP+3)*40+STAR_LEFT
        sta COLRAM+(STAR_TOP+3)*40+STAR_LEFT+1
        sta COLRAM+(STAR_TOP+3)*40+STAR_LEFT+2
        sta COLRAM+(STAR_TOP+3)*40+STAR_LEFT+3
        rts

; shake_update : turn the shake counter into scroll register offsets (applied by the IRQ)
shake_update:
        lda shake
        beq @still
        dec shake
        jsr rnd
        and #7
        sta zp_shk_x
        jsr rnd
        and #3
        clc
        adc #1
        sta zp_shk_y
        rts
@still: lda #0
        sta zp_shk_x
        lda #3
        sta zp_shk_y
        rts

; ============================================================================
;  TEXT AND HUD
; ============================================================================
rowoff_lo: !for r, 0, 24 { !byte <(r*40) }
rowoff_hi: !for r, 0, 24 { !byte >(r*40) }

; print_str : zp_p0 -> string ($FF terminated, screen codes) ; A = colour, X = column, Y = row
print_str:
        sta zp_t0
        txa
        clc
        adc rowoff_lo,y
        sta zp_t1
        lda rowoff_hi,y
        adc #0
        sta zp_t2
        lda zp_t1
        sta zp_p1
        sta zp_t3
        lda zp_t2
        clc
        adc #>SCREEN
        sta zp_p1+1
        lda zp_t2
        clc
        adc #>COLRAM
        sta zp_t4
        ldy #0
@l:     lda (zp_p0),y
        cmp #$ff
        beq @d
        sta (zp_p1),y
        lda zp_t0
        sta (zp_t3),y
        iny
        bne @l
@d:     rts

!macro prt .str, .x, .y, .col {
        lda #<.str
        sta zp_p0
        lda #>.str
        sta zp_p0+1
        ldx #.x
        ldy #.y
        lda #.col
        jsr print_str
}

; fill_screen : A = screen code, X = colour
fill_screen:
        ldy #0
-       sta SCREEN,y
        sta SCREEN+$100,y
        sta SCREEN+$200,y
        sta SCREEN+$2e8,y
        iny
        bne -
        txa
        ldy #0
-       sta COLRAM,y
        sta COLRAM+$100,y
        sta COLRAM+$200,y
        sta COLRAM+$2e8,y
        iny
        bne -
        rts

; draw_scene : paint the tree picture (screen + colour RAM)
draw_scene:
        ldy #0
-       lda tree_screen,y
        sta SCREEN,y
        lda tree_screen+$100,y
        sta SCREEN+$100,y
        lda tree_screen+$200,y
        sta SCREEN+$200,y
        lda tree_screen+$2e8,y
        sta SCREEN+$2e8,y
        lda tree_colour,y
        sta COLRAM,y
        lda tree_colour+$100,y
        sta COLRAM+$100,y
        lda tree_colour+$200,y
        sta COLRAM+$200,y
        lda tree_colour+$2e8,y
        sta COLRAM+$2e8,y
        iny
        bne -
        rts

; ---------------------------------------------------------------- captions on the snow
cap_lo: !byte <cap0,<cap1,<cap2,<cap3,<cap4
cap_hi: !byte >cap0,>cap1,>cap2,>cap3,>cap4
cap_col: !byte 3,5,7,6,2
cap_x:  !byte 2,4,8,7,5
cap0:   !scr "the christmas tree of doom awakens!",$ff
cap1:   !scr "phase 1: a little festive cheer",$ff
cap2:   !scr "phase 2: tinsel terror!",$ff
cap3:   !scr "phase 3: the star of evil!",$ff
cap4:   !scr "final phase: christmas chaos!",$ff

; caption_show : A = caption number 0..4
caption_show:
        sta zp_t6
        jsr clear_row23
        ldx zp_t6
        lda cap_lo,x
        sta zp_p0
        lda cap_hi,x
        sta zp_p0+1
        lda cap_col,x
        sta zp_t5
        lda cap_x,x
        tax
        lda zp_t5
        ldy #23
        jsr print_str
        lda #160
        sta caption
        rts

clear_row23:
        ldy #39
        lda #32
-       sta SCREEN+23*40,y
        dey
        bpl -
        rts

restore_row23:
        ldy #39
-       lda tree_screen+23*40,y
        sta SCREEN+23*40,y
        lda tree_colour+23*40,y
        sta COLRAM+23*40,y
        dey
        bpl -
        rts

caption_tick:
        lda caption
        beq @r
        dec caption
        bne @r
        jsr restore_row23
@r:     rts

; ---------------------------------------------------------------- HUD
; Row 0: SCORE nnnnnn   LIVES hhhhh   WPN xxxx        Row 1: TREE [bar]
hud_init:
        +prt hud_t0, 0, 0, 1
        +prt hud_t1, 14, 0, 1
        +prt hud_t2, 27, 0, 1
        +prt hud_t3, 0, 1, 1
        lda #$0f
        sta hudflag
        rts
hud_t0: !scr "score ",$ff
hud_t1: !scr "lives",$ff
hud_t2: !scr "wpn",$ff
hud_t3: !scr "tree",$ff
wpn_names: !scr "std dbl tri exp gold"

hud_draw:
        lda hudflag
        beq @r
        and #1
        beq @nsc
        ; score digits: score2 score1 score0 -> 6 chars at col 6
        ldx #0
        lda score2
        jsr @two
        lda score1
        jsr @two
        lda score0
        jsr @two
@nsc:   lda hudflag
        and #2
        beq @nli
        ldx #0
@hl:    cpx lives
        bcs @hno
        lda #CH_HEART
        sta SCREEN+20,x
        lda #2
        sta COLRAM+20,x
        jmp @hn
@hno:   lda #32
        sta SCREEN+20,x
@hn:    inx
        cpx #5
        bne @hl
@nli:   lda hudflag
        and #4
        beq @nwp
        lda golden
        beq @std
        ldx #16
        lda #7
        jmp @wp
@std:   lda weapon
        asl
        asl
        tax
        lda #1
@wp:    sta zp_t2
        ldy #0
-       lda wpn_names,x
        sta SCREEN+31,y
        lda zp_t2
        sta COLRAM+31,y
        inx
        iny
        cpy #4
        bne -
@nwp:   lda hudflag
        and #8
        beq @nbar
        jsr draw_bar
@nbar:  lda #0
        sta hudflag
@r:     rts
; .two : print BCD byte in A as two digits at SCREEN+6+X, X += 2
@two:   pha
        lsr
        lsr
        lsr
        lsr
        clc
        adc #48
        sta SCREEN+6,x
        lda #7
        sta COLRAM+6,x
        pla
        and #$0f
        clc
        adc #48
        sta SCREEN+7,x
        lda #7
        sta COLRAM+7,x
        inx
        inx
        rts

draw_bar:
        lda bhp                         ; colour by health
        ldx #5
        cmp #161
        bcs +
        ldx #7
        cmp #81
        bcs +
        ldx #8
        cmp #31
        bcs +
        ldx #2
+       stx zp_t2
        ldx #0                          ; cell
@c:     txa
        asl
        asl
        asl
        sta zp_t0                       ; cell * 8
        lda bhp
        sec
        sbc zp_t0
        bcs +
        lda #0
        jmp @st
+       cmp #8
        bcc @st
        lda #8
@st:    clc
        adc #CH_BAR0
        sta SCREEN+40+5,x
        lda zp_t2
        sta COLRAM+40+5,x
        inx
        cpx #30
        bne @c
        rts
; ============================================================================
;  SCREENS AND GAME STATES
; ============================================================================
rainbow: !byte 2,7,5,3,4,1,6,7           ; text colours must stay 0-7 (bit 3 = multicolour!)

title1: !scr "christmas tree of doom",$ff
title2: !scr "a christmas chaos 2026 production",$ff
title3: !scr "press fire or return to start",$ff
title4: !scr "joystick port 2  -  or wasd + space",$ff
title5: !scr "hi-score",$ff

; print_bcd3 : zp_p0 -> lowest of 3 BCD bytes, A = colour, X = column, Y = row (6 digits)
print_bcd3:
        sta zp_t0
        txa
        clc
        adc rowoff_lo,y
        sta zp_t1
        lda rowoff_hi,y
        adc #0
        sta zp_t2
        lda zp_t1
        sta zp_p1
        sta zp_t3
        lda zp_t2
        clc
        adc #>SCREEN
        sta zp_p1+1
        lda zp_t2
        clc
        adc #>COLRAM
        sta zp_t4
        ldx #2
        lda #0
        sta zp_t5
@b:     txa
        tay
        lda (zp_p0),y
        pha
        lsr
        lsr
        lsr
        lsr
        clc
        adc #48
        ldy zp_t5
        sta (zp_p1),y
        lda zp_t0
        sta (zp_t3),y
        iny
        pla
        and #$0f
        clc
        adc #48
        sta (zp_p1),y
        lda zp_t0
        sta (zp_t3),y
        iny
        sty zp_t5
        dex
        bpl @b
        rts

; hi_update : keep the best score of the session
hi_update:
        lda #0
        sta newhi
        lda score2
        cmp hi2
        bcc @no
        bne @yes
        lda score1
        cmp hi1
        bcc @no
        bne @yes
        lda score0
        cmp hi0
        bcc @no
        beq @no
@yes:   lda score0
        sta hi0
        lda score1
        sta hi1
        lda score2
        sta hi2
        lda #1
        sta newhi
@no:    rts

; ---------------------------------------------------------------- title screen
title_start:
        jsr sound_off
        lda #ST_TITLE
        sta state
        lda #0
        sta bphase
        sta shake
        sta bflash
        sta spd
        sta batk
        sta state_t
        sta pcool
        jsr clear_pool
        jsr draw_scene
        lda #5
        sta BGCOL1
        lda #13
        sta BGCOL2
        lda #0
        sta zp_shk_x
        lda #3
        sta zp_shk_y
        ; rows 22-24 become the text area
        ldx #0
-       lda #32
        sta SCREEN+22*40,x
        sta SCREEN+23*40,x
        sta SCREEN+24*40,x
        inx
        cpx #40
        bne -
        +prt title1, 9, 0, 7
        +prt title2, 3, 1, 3
        +prt title3, 5, 22, 1
        +prt title4, 2, 23, 3
        +prt title5, 12, 24, 5
        lda #<hi0
        sta zp_p0
        lda #>hi0
        sta zp_p0+1
        ldx #21
        ldy #24
        lda #7
        jsr print_bcd3
        ; scatter the snowflakes
        ldx #15
@sn:    jsr rnd
        and #31
        sta snow_x,x
        jsr rnd
        and #15
        clc
        adc #2
        sta snow_y,x
        dex
        bpl @sn
        ; holly in the corners
        ldx #0
-       lda holly_scr,x
        sta SCREEN+2*40+1,x
        sta SCREEN+2*40+35,x
        lda #5
        sta COLRAM+2*40+1,x
        sta COLRAM+2*40+35,x
        inx
        cpx #4
        bne -
        ; the elf patrols the bottom of the screen
        lda #0
        sta pstate
        sta pinv
        sta px_h
        lda #40
        sta px_l
        lda #PLY_MAXY
        sta py
        lda #1
        sta eye_dir
        lda #92
        sta pcx
        lda #170
        sta pcy
        lda #0
        jsr start_song
        rts
holly_scr: !byte CH_HOLLY, CH_BERRY, CH_HOLLY, CH_TWINKLE

title_run:
        jsr tree_anim
        jsr shake_update
        ; rainbow title
        ldx #21
@t:     txa
        clc
        adc tanim
        lsr
        lsr
        and #7
        tay
        lda rainbow,y
        sta COLRAM+9,x
        dex
        bpl @t
        ; blinking prompt
        lda tanim
        and #16
        beq +
        lda #1
        jmp @bl
+       lda #11
@bl:    ldx #28
-       sta COLRAM+22*40+5,x
        dex
        bpl -
        ; the elf strolls to and fro, flying stars flutter about
        lda px_l
        clc
        adc eye_dir
        sta px_l
        lda px_l
        cmp #230
        bcc +
        lda #<-1
        sta eye_dir
+       lda px_l
        cmp #30
        bcs +
        lda #1
        sta eye_dir
+       inc panim
        lda zp_frame
        and #1
        beq +
        inc panim
+       lda zp_frame
        and #63
        bne @nospawn
        jsr sp_clear
        jsr rnd
        and #127
        clc
        adc #50
        sta sp_xl
        lda #0
        sta sp_xh
        lda #60
        sta sp_y
        lda #7
        sta sp_dy
        lda #<-5
        sta sp_dx
        lda #250
        sta sp_t2
        lda #3
        sta sp_col
        lda #T_FS
        jsr spawn
@nospawn:
        jsr objects_update
        jsr snow_update
        inc state_t
        !ifdef AUTOPLAY {
        lda state_t
        cmp #40
        bcc @nostart
        jmp game_start
        }
        lda inp
        and #$30
        beq @nostart
        lda inp_old
        and #$30
        bne @nostart
        lda #SFX_START
        jsr sfx_play
        jmp game_start
@nostart:
        rts

; falling snow on the title screen (only ever draws on empty cells)
snow_update:
        lda zp_frame
        and #3
        beq @go
        rts
@go:
        ldx #15
@s:     stx zp_t6
        ldy snow_y,x
        lda rowoff_lo,y
        clc
        adc snow_x,x
        sta zp_p0
        lda rowoff_hi,y
        adc #0
        clc
        adc #>SCREEN
        sta zp_p0+1
        ldy #0
        lda (zp_p0),y
        cmp #CH_TWINKLE
        bne +
        lda #32
        sta (zp_p0),y
+       ldx zp_t6
        inc snow_y,x
        lda snow_y,x
        cmp #22
        bcc +
        lda #2
        sta snow_y,x
        jsr rnd
        and #31
        sta zp_t0
        jsr rnd
        and #7
        clc
        adc zp_t0
        sta snow_x,x
+       jsr rnd
        and #3
        bne +
        ldx zp_t6
        inc snow_x,x
        lda snow_x,x
        cmp #40
        bcc +
        lda #0
        sta snow_x,x
+       ldx zp_t6
        ldy snow_y,x
        lda rowoff_lo,y
        clc
        adc snow_x,x
        sta zp_p0
        lda rowoff_hi,y
        adc #0
        clc
        adc #>SCREEN
        sta zp_p0+1
        ldy #0
        lda (zp_p0),y
        cmp #32
        bne +
        lda #CH_TWINKLE
        sta (zp_p0),y
        lda zp_p0+1
        clc
        adc #>(COLRAM-SCREEN)
        sta zp_p0+1
        lda #1
        sta (zp_p0),y
+       ldx zp_t6
        dex
        bmi @r
        jmp @s
@r:     rts

; ---------------------------------------------------------------- starting a game
game_start:
        jsr sound_off
        lda #0
        sta score0
        sta score1
        sta score2
        sta weapon
        sta golden
        sta bhp
        sta bphase
        sta batk
        sta spd
        sta shake
        sta bflash
        sta panim
        sta pstate
        sta pinv
        sta px_h
        sta intro_t
        sta caption
        lda #3
        sta lives
        lda #172
        sta px_l
        lda #PLY_MAXY
        sta py
        lda #<92
        sta pcx
        lda #PLY_MAXY+10
        sta pcy
        lda #100
        sta putimer
        jsr clear_pool
        jsr draw_scene
        jsr hud_init
        lda #ST_INTRO
        sta state
        lda #0
        jsr caption_show
        lda #SFX_PHASE
        jsr sfx_play
        lda #40
        sta shake
        rts

intro_run:
        inc intro_t
        lda #20
        sta pcool                       ; no shooting until the tree has woken up
        lda bhp
        cmp #BOSS_MAX
        bcs +
        clc
        adc #2
        sta bhp
        lda hudflag
        ora #8
        sta hudflag
+       jsr player_update
        jsr tree_anim
        jsr shake_update
        jsr caption_tick
        jsr hud_draw
        lda intro_t
        cmp #150
        bcc @r
        lda #ST_PLAY
        sta state
        lda #1
        jsr start_song
        !ifdef LOWHP {
        lda #LOWHP
        sta bhp
        lda #$0f
        sta hudflag
        }
@r:     rts

; ---------------------------------------------------------------- the game proper
play_run:
        jsr player_update
        jsr bullets_update
        jsr objects_update
        jsr player_collide
        jsr boss_update
        jsr tree_anim
        jsr shake_update
        jsr caption_tick
        jsr hud_draw
        lda bhp
        bne +
        jmp boom_start
+       lda lives
        bne @r
        lda pstate
        cmp #2
        bne @r
        lda ptimer
        cmp #80
        bcc @r
        jmp over_start
@r:     rts

; ---------------------------------------------------------------- the tree explodes
boom_start:
        lda #ST_BOOM
        sta state
        lda #0
        sta state_t
        sta caption
        sta b_act
        sta b_act+1
        sta b_act+2
        sta batk
        jsr sound_off
        jsr restore_row23
        ldx #NOBJ-1
        lda #0
-       sta o_type,x
        dex
        bpl -
        lda #SFX_EXPL
        jsr sfx_play
        ; completion bonus: 5000 + 1000 per remaining life
        lda #0
        ldx #$50
        jsr addscore
        ldx lives
        beq @nb
@bl:    lda #0
        stx zp_t7
        ldx #$10
        jsr addscore
        ldx zp_t7
        dex
        bne @bl
@nb:    jsr hud_draw
        rts

boom_run:
        inc state_t
        lda #5
        sta shake
        lda #20
        sta pcool
        jsr player_update
        jsr tree_anim
        jsr shake_update
        lda #0
        sta pinv
        ; border flashes
        jsr rnd
        and #15
        sta BORDER
        ; eat the tree: 10 random cells per frame
        lda #10
        sta ac_i
@cell:  jsr rnd
        and #15
        clc
        adc #2
        sta zp_t0                       ; row 2..17
        jsr rnd
        and #3
        bne +
        lda zp_t0
        clc
        adc #4                          ; sometimes lower down
        sta zp_t0
+       jsr rnd
        and #31
        clc
        adc #6
        sta zp_t1                       ; column
        ldy zp_t0
        lda rowoff_lo,y
        clc
        adc zp_t1
        sta zp_p0
        sta zp_p1
        lda rowoff_hi,y
        adc #0
        sta zp_t2
        clc
        adc #>SCREEN
        sta zp_p0+1
        lda zp_t2
        clc
        adc #>COLRAM
        sta zp_p1+1
        ldy #0
        lda state_t
        cmp #110
        bcs @gone
        lda (zp_p0),y
        cmp #32
        beq @skip
        lda #CH_TWINKLE
        sta (zp_p0),y
        jsr rnd
        and #7
        tax
        lda rainbow,x
        sta (zp_p1),y
        jmp @skip
@gone:  lda #32
        sta (zp_p0),y
@skip:  dec ac_i
        bne @cell
        ; fireballs
        lda state_t
        and #3
        bne @nof
        jsr sp_clear
        jsr rnd
        and #127
        clc
        adc #90
        sta sp_xl
        lda #0
        sta sp_xh
        jsr rnd
        and #63
        clc
        adc #80
        sta sp_y
        lda #8
        sta sp_col
        lda #T_EX
        jsr spawn
@nof:   lda state_t
        and #7
        bne @nos
        lda #SFX_EXPL
        jsr sfx_play
@nos:   jsr objects_update
        lda state_t
        cmp #200
        bcc @r
        lda #0
        sta BORDER
        jmp win_start
@r:     rts

; ---------------------------------------------------------------- victory
win_t1: !scr "christmas saved!",$ff
win_t2: !scr "the tree of doom is defeated",$ff
win_t3: !scr "final score",$ff
win_t4: !scr "bonus: 5000 + 1000 per life left",$ff
win_t5: !scr "new high score!",$ff
win_t6: !scr "hi-score",$ff
win_t7: !scr "press fire to play again",$ff
win_t8: !scr "deck the halls. dodge the baubles.",$ff
win_t9: !scr "save christmas.",$ff

win_start:
        jsr sound_off
        lda #32
        ldx #1
        jsr fill_screen
        lda #0
        sta zp_shk_x
        sta shake
        sta batk
        sta BORDER
        lda #3
        sta zp_shk_y
        jsr clear_pool
        jsr hi_update
        lda #ST_WIN
        sta state
        lda #0
        sta state_t
        lda #2
        jsr start_song
        +prt win_t1, 12, 4, 7
        +prt win_t2, 6, 6, 5
        +prt win_t3, 8, 9, 3
        lda #<score0
        sta zp_p0
        lda #>score0
        sta zp_p0+1
        ldx #20
        ldy #9
        lda #1
        jsr print_bcd3
        +prt win_t4, 4, 11, 7
        lda newhi
        beq @nohi
        +prt win_t5, 12, 13, 2
        jmp @hid
@nohi:  +prt win_t6, 10, 13, 5
        lda #<hi0
        sta zp_p0
        lda #>hi0
        sta zp_p0+1
        ldx #20
        ldy #13
        lda #7
        jsr print_bcd3
@hid:   +prt win_t8, 3, 16, 3
        +prt win_t9, 12, 17, 3
        +prt win_t7, 8, 21, 1
        jsr decorate_border
        ; the elf celebrates
        lda #0
        sta pstate
        sta pinv
        sta px_h
        lda #164
        sta px_l
        lda #150
        sta py
        rts

; a frame of holly and twinkles around the edge of the end screens
decorate_border:
        ldx #39
-       lda deco_row,x
        sta SCREEN,x
        sta SCREEN+24*40,x
        lda deco_col,x
        sta COLRAM,x
        sta COLRAM+24*40,x
        dex
        bpl -
        rts
deco_row: !for i, 0, 13 { !byte CH_HOLLY, CH_BERRY, CH_TWINKLE }
deco_col: !for i, 0, 13 { !byte 5, 2, 7 }

win_run:
        inc state_t
        inc panim
        lda zp_frame
        and #1
        beq +
        inc panim
+       ldx #15
@w:     txa
        clc
        adc state_t
        lsr
        and #7
        tay
        lda rainbow,y
        sta COLRAM+4*40+12,x
        dex
        bpl @w
        lda zp_frame
        and #15
        bne @nofw
        jsr sp_clear                    ; fireworks
        jsr rnd
        and #127
        clc
        adc #60
        sta sp_xl
        lda #0
        sta sp_xh
        jsr rnd
        and #63
        clc
        adc #60
        sta sp_y
        jsr rnd
        and #7
        tax
        lda rainbow,x
        sta sp_col
        lda #T_EX
        jsr spawn
@nofw:  jsr objects_update
        ; bounce the elf up and down
        lda state_t
        and #31
        tax
        lda sine32,x
        clc
        adc #150
        sta py
        !ifdef AUTOPLAY {
        lda state_t
        cmp #200
        bcc +
        jmp title_start
+       }
        lda state_t
        cmp #60
        bcc @r
        jmp restart_check
@r:     rts

restart_check:
        lda inp
        and #$30
        beq @r
        lda inp_old
        and #$30
        bne @r
        jmp title_start
@r:     rts

; ---------------------------------------------------------------- game over
over_t1: !scr "g a m e   o v e r",$ff
over_t2: !scr "the tree of doom wins...",$ff
over_t3: !scr "final score",$ff
over_t4: !scr "christmas is cancelled!",$ff
over_t5: !scr "press fire to try again",$ff

over_start:
        jsr sound_off
        lda #32
        ldx #1
        jsr fill_screen
        lda #0
        sta zp_shk_x
        sta shake
        sta batk
        sta BORDER
        lda #3
        sta zp_shk_y
        lda #5
        sta BGCOL1
        lda #13
        sta BGCOL2
        jsr clear_pool
        jsr hi_update
        lda #ST_OVER
        sta state
        lda #0
        sta state_t
        lda #2
        sta pstate                      ; elf is gone
        lda #3
        jsr start_song
        +prt over_t1, 12, 6, 2
        +prt over_t2, 8, 8, 3
        +prt over_t3, 8, 11, 3
        lda #<score0
        sta zp_p0
        lda #>score0
        sta zp_p0+1
        ldx #20
        ldy #11
        lda #1
        jsr print_bcd3
        lda newhi
        beq @nohi
        +prt win_t5, 12, 13, 7
        jmp @hid
@nohi:  +prt win_t6, 10, 13, 5
        lda #<hi0
        sta zp_p0
        lda #>hi0
        sta zp_p0+1
        ldx #20
        ldy #13
        lda #7
        jsr print_bcd3
@hid:   +prt over_t4, 8, 16, 2
        +prt over_t5, 8, 21, 1
        jsr decorate_border
        rts

over_run:
        lda #0
        sta SPR_EN
        sta b_act
        sta b_act+1
        sta b_act+2
        inc state_t
        ldx #16
@w:     txa
        clc
        adc state_t
        lsr
        lsr
        and #1
        tay
        lda over_cols,y
        sta COLRAM+6*40+12,x
        dex
        bpl @w
        !ifdef AUTOPLAY {
        lda state_t
        cmp #200
        bcc +
        jmp title_start
+       }
        lda state_t
        cmp #60
        bcc @r
        jmp restart_check
@r:     rts
over_cols: !byte 2,1
; ===== GENERATED DATA (tools/gen.py) - charset, sprites, tree map, tables, music =====

SP_ELF1 = 64
SP_ELF2 = 65
SP_EXPL0 = 66
SP_EXPL1 = 67
SP_EXPL2 = 68
SP_EXPL3 = 69
SP_PB = 70
SP_PBG = 71
SP_PBX = 72
SP_EB0 = 73
SP_EB1 = 74
SP_AN0 = 75
SP_AN1 = 76
SP_LI0 = 77
SP_LI1 = 78
SP_ST0 = 79
SP_ST1 = 80
SP_CANE_R = 81
SP_CANE_L = 82
SP_BR0 = 83
SP_BR1 = 84
SP_TI0 = 85
SP_TI1 = 86
SP_GI0 = 87
SP_GI1 = 88
SP_BS0 = 89
SP_BS1 = 90
SP_BS2 = 91
SP_OR0 = 92
SP_OR1 = 93
SP_FS = 94
SPRITE_COUNT = 31

; char codes
CH_FILLA = 64
CH_BAUBLE = 71
CH_LIGHT = 72
CH_TINSEL = 73
CH_EYE_L = 77
CH_EYE_R = 80
CH_MOUTH_L = 83
CH_MOUTH_R = 86
CH_TEETH_A = 84
CH_TEETH_B = 85
CH_BAR0 = 87
CH_HEART = 96
CH_SNOW_TOP = 97
CH_SNOW_FILL = 98
CH_HOLLY = 100
CH_BERRY = 101
CH_TWINKLE = 102
CH_STAR_NORMAL = 103
CH_STAR_EVIL = 119
CH_CHAR_FIRST = 64
STAR_TOP = 2
STAR_LEFT = 18

CHAR_LAST = 134
* = $4a00
charset_custom:
    !byte $66,$99,$65,$59,$96,$66,$59,$95
    !byte $99,$56,$66,$99,$65,$96,$59,$66
    !byte $59,$96,$65,$66,$5a,$99,$65,$59
    !byte $00,$00,$00,$00,$00,$02,$09,$25
    !byte $00,$02,$09,$29,$96,$a6,$99,$95
    !byte $00,$00,$00,$00,$00,$80,$60,$98
    !byte $00,$80,$60,$58,$96,$66,$5a,$96
    !byte $66,$bd,$ef,$ff,$ff,$7e,$59,$95
    !byte $66,$99,$7d,$7d,$aa,$66,$59,$95
    !byte $66,$d9,$b5,$7b,$9e,$67,$59,$95
    !byte $3f,$3f,$5f,$3f,$2f,$7f,$3f,$3b
    !byte $ff,$df,$ff,$fd,$ff,$bf,$ff,$f7
    !byte $ff,$ff,$ff,$ef,$ff,$ff,$fd,$ff
    !byte $00,$00,$0f,$ff,$0f,$0f,$3c,$00
    !byte $00,$00,$0f,$ff,$c3,$c3,$3c,$00
    !byte $00,$00,$0f,$ff,$f0,$f0,$3c,$00
    !byte $00,$00,$f0,$ff,$0f,$0f,$3c,$00
    !byte $00,$00,$f0,$ff,$c3,$c3,$3c,$00
    !byte $00,$00,$f0,$ff,$f0,$f0,$3c,$00
    !byte $00,$00,$0f,$30,$30,$0f,$00,$00
    !byte $00,$00,$ff,$cc,$00,$33,$ff,$00
    !byte $00,$00,$ff,$33,$00,$cc,$ff,$00
    !byte $00,$00,$f0,$0c,$0c,$f0,$00,$00
    !byte $00,$00,$00,$aa,$aa,$00,$00,$00
    !byte $00,$80,$80,$80,$80,$80,$80,$00
    !byte $00,$c0,$c0,$c0,$c0,$c0,$c0,$00
    !byte $00,$e0,$e0,$e0,$e0,$e0,$e0,$00
    !byte $00,$f0,$f0,$f0,$f0,$f0,$f0,$00
    !byte $00,$f8,$f8,$f8,$f8,$f8,$f8,$00
    !byte $00,$fc,$fc,$fc,$fc,$fc,$fc,$00
    !byte $00,$fe,$fe,$fe,$fe,$fe,$fe,$00
    !byte $00,$ff,$ff,$ff,$ff,$ff,$ff,$00
    !byte $00,$6c,$fe,$fe,$7c,$38,$10,$00
    !byte $30,$7a,$ff,$ff,$ff,$ff,$ff,$ff
    !byte $ff,$ff,$fe,$ff,$ff,$ff,$7f,$ff
    !byte $ff,$ef,$c7,$ef,$ff,$f7,$ff,$ff
    !byte $00,$66,$fc,$7c,$3c,$7e,$ce,$00
    !byte $00,$30,$78,$78,$30,$00,$00,$00
    !byte $00,$10,$10,$7c,$10,$10,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$01,$01,$01,$03,$03,$07,$07
    !byte $00,$00,$00,$00,$80,$80,$c0,$c0
    !byte $00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$7f,$3f,$1f,$07
    !byte $07,$0f,$0f,$0f,$ff,$ff,$ff,$ff
    !byte $c0,$e0,$e0,$e0,$ff,$ff,$ff,$ff
    !byte $00,$00,$00,$00,$fc,$f8,$f0,$c0
    !byte $03,$01,$00,$00,$00,$00,$00,$00
    !byte $ff,$ff,$7f,$7f,$7f,$7f,$ff,$ff
    !byte $ff,$ff,$fc,$fc,$fc,$fc,$fe,$fe
    !byte $80,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$01,$01,$01,$01,$02,$00,$00
    !byte $fc,$f8,$e0,$c0,$00,$00,$00,$00
    !byte $7e,$3f,$0f,$07,$01,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$80,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$01,$01,$01,$03,$03,$07,$07
    !byte $00,$00,$00,$00,$80,$80,$c0,$c0
    !byte $00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$7f,$3f,$1f,$07
    !byte $07,$0f,$0f,$0f,$f9,$e1,$81,$87
    !byte $c0,$e0,$e0,$e0,$9f,$87,$81,$e1
    !byte $00,$00,$00,$00,$fc,$f8,$f0,$c0
    !byte $03,$01,$00,$00,$00,$00,$00,$00
    !byte $9f,$ff,$7f,$7f,$7f,$7f,$f5,$e0
    !byte $f9,$ff,$fc,$fc,$fc,$fc,$56,$06
    !byte $80,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$01,$01,$01,$01,$02,$00,$00
    !byte $e8,$f8,$e0,$c0,$00,$00,$00,$00
    !byte $2e,$3f,$0f,$07,$01,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$80,$00,$00
* = $5000
sprite_data:
    !byte $00,$14,$00,$00,$14,$00,$00,$ff,$00,$03,$ff,$c0,$0f,$ff,$f0,$15
    !byte $55,$54,$05,$55,$50,$07,$55,$d0,$05,$55,$5f,$05,$fd,$55,$01,$55
    !byte $45,$00,$aa,$05,$0a,$aa,$a1,$1a,$aa,$a9,$1a,$ff,$a5,$0a,$aa,$a0
    !byte $0a,$aa,$a0,$02,$82,$80,$02,$82,$80,$0f,$c3,$f0,$0f,$c3,$f0,$00
    !byte $00,$14,$00,$00,$14,$00,$00,$ff,$00,$03,$ff,$c0,$0f,$ff,$f0,$15
    !byte $55,$54,$05,$55,$50,$07,$55,$d0,$05,$55,$5f,$05,$fd,$55,$01,$55
    !byte $45,$00,$aa,$05,$0a,$aa,$a1,$1a,$aa,$a9,$1a,$ff,$a5,$0a,$aa,$a0
    !byte $0a,$aa,$a0,$0a,$00,$a0,$0a,$00,$a0,$3f,$00,$fc,$3f,$00,$fc,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$28,$00,$00,$d7
    !byte $00,$00,$eb,$00,$00,$28,$00,$00,$3c,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$c0,$00,$00,$f0,$00,$00,$f0,$c0,$00,$e3,$00,$00
    !byte $ee,$c0,$3c,$ea,$00,$0b,$8a,$00,$0e,$97,$b0,$02,$54,$b0,$03,$95
    !byte $bc,$03,$92,$80,$00,$92,$00,$0c,$a2,$c0,$0e,$ee,$80,$0c,$ee,$f0
    !byte $00,$e3,$c0,$00,$30,$c0,$00,$30,$00,$00,$30,$00,$00,$00,$00,$00
    !byte $3f,$0e,$00,$3f,$cc,$00,$02,$c2,$c0,$0e,$0a,$c0,$0e,$aa,$c3,$02
    !byte $a8,$3c,$02,$64,$a3,$cf,$52,$03,$f8,$90,$20,$ca,$41,$a0,$28,$52
    !byte $b0,$e2,$95,$2c,$ff,$15,$2c,$00,$60,$8c,$0e,$a2,$a0,$08,$a8,$2b
    !byte $38,$aa,$3b,$3e,$38,$0f,$3f,$3b,$03,$0f,$3b,$00,$0c,$38,$00,$00
    !byte $a0,$20,$00,$28,$03,$02,$80,$80,$00,$0a,$22,$00,$bc,$08,$00,$b2
    !byte $c8,$0a,$0e,$c0,$2c,$0f,$00,$c8,$00,$c0,$00,$00,$30,$00,$02,$2f
    !byte $c0,$00,$08,$02,$03,$ab,$0a,$c0,$03,$28,$c2,$02,$c0,$03,$22,$00
    !byte $22,$38,$38,$02,$80,$00,$00,$a8,$00,$00,$80,$20,$00,$32,$80,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$28,$00,$00
    !byte $5a,$00,$02,$5a,$80,$01,$5a,$80,$02,$5a,$80,$02,$aa,$80,$02,$aa
    !byte $c0,$02,$aa,$c0,$02,$ab,$c0,$02,$ab,$c0,$02,$af,$c0,$00,$af,$00
    !byte $00,$3c,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$28,$00,$00,$aa,$00,$01,$6a,$80,$01,$6a,$80,$09
    !byte $6a,$a0,$09,$6a,$a0,$09,$6a,$a0,$0a,$aa,$a0,$2a,$aa,$ac,$2a,$aa
    !byte $bc,$2a,$aa,$bc,$0a,$aa,$f0,$0a,$aa,$f0,$0a,$ab,$f0,$0a,$ab,$f0
    !byte $02,$af,$c0,$02,$af,$c0,$00,$bf,$00,$00,$3c,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$3c,$00,$00,$6a,$00,$02
    !byte $6a,$80,$0d,$6a,$b0,$01,$6a,$80,$01,$7e,$80,$0a,$be,$a0,$3a,$ff
    !byte $ac,$0a,$be,$a0,$02,$be,$80,$02,$aa,$80,$0e,$aa,$b0,$02,$aa,$80
    !byte $00,$aa,$00,$00,$3c,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$3c,$00,$00,$14,$00,$00,$28,$00,$00,$6a,$00,$01,$6a,$80,$01
    !byte $6a,$80,$09,$6a,$a0,$09,$6a,$a0,$0a,$aa,$a0,$0a,$aa,$a0,$0a,$aa
    !byte $b0,$0a,$aa,$b0,$0a,$aa,$f0,$0a,$aa,$f0,$0a,$ab,$f0,$02,$ab,$c0
    !byte $02,$af,$c0,$00,$af,$00,$00,$3c,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$3c,$00,$00,$14,$00,$00,$28,$00,$00,$aa,$00,$02,$aa,$80,$02
    !byte $aa,$80,$0a,$aa,$a0,$0a,$aa,$a0,$0a,$a5,$a0,$0a,$a9,$a0,$0a,$aa
    !byte $b0,$0a,$aa,$b0,$0a,$aa,$f0,$0a,$aa,$f0,$0a,$ab,$f0,$02,$ab,$c0
    !byte $02,$af,$c0,$00,$af,$00,$00,$3c,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$aa,$00,$00,$aa,$00,$02,$aa,$80,$02
    !byte $aa,$80,$0a,$aa,$a0,$0e,$aa,$b0,$0b,$eb,$e0,$09,$69,$60,$09,$e9
    !byte $f0,$0a,$aa,$b0,$0a,$aa,$f0,$0a,$77,$f0,$0a,$ab,$f0,$02,$ab,$c0
    !byte $02,$af,$c0,$00,$af,$00,$00,$bf,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$aa,$00,$00,$aa,$00,$02,$aa,$80,$02
    !byte $aa,$80,$0a,$aa,$a0,$0e,$aa,$b0,$0b,$eb,$e0,$09,$69,$60,$09,$e9
    !byte $f0,$0a,$aa,$b0,$0a,$aa,$f0,$0a,$dd,$f0,$0a,$ab,$f0,$02,$ab,$c0
    !byte $02,$af,$c0,$00,$af,$00,$00,$bf,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$28,$00,$00,$28,$00,$00,$96,$00,$00,$96
    !byte $00,$00,$96,$00,$00,$28,$00,$00,$28,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$28,$00,$00,$aa,$00,$00,$aa,$00,$00,$96,$00,$00,$96
    !byte $00,$00,$96,$00,$00,$aa,$00,$00,$aa,$00,$00,$28,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$18,$00,$00,$18,$00,$00
    !byte $18,$00,$00,$28,$00,$05,$6a,$a0,$1a,$aa,$a8,$0a,$aa,$a0,$02,$aa
    !byte $80,$02,$aa,$80,$00,$aa,$00,$00,$aa,$00,$00,$aa,$00,$01,$aa,$80
    !byte $02,$82,$80,$02,$82,$80,$02,$00,$80,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$01,$00,$80,$01,$42,$80,$01
    !byte $82,$80,$01,$9a,$80,$00,$aa,$00,$00,$aa,$00,$00,$aa,$00,$01,$aa
    !byte $80,$02,$aa,$80,$06,$aa,$a0,$1a,$aa,$a8,$0a,$aa,$a0,$00,$28,$00
    !byte $00,$28,$00,$00,$28,$00,$00,$28,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$03,$40,$00,$34
    !byte $c0,$00,$14,$40,$00,$05,$00,$00,$0f,$00,$00,$03,$c0,$00,$00,$50
    !byte $00,$00,$50,$00,$00,$3c,$00,$00,$0f,$00,$00,$01,$40,$00,$01,$40
    !byte $00,$00,$f0,$00,$00,$3c,$00,$00,$14,$00,$00,$05,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$01,$c0,$00
    !byte $03,$1c,$00,$01,$14,$00,$00,$50,$00,$00,$f0,$00,$03,$c0,$00,$05
    !byte $00,$00,$14,$00,$00,$3c,$00,$00,$f0,$00,$01,$40,$00,$01,$40,$00
    !byte $0f,$00,$00,$3c,$00,$00,$14,$00,$00,$50,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$00,$08
    !byte $2a,$20,$2a,$2a,$28,$0a,$aa,$a8,$2a,$6a,$aa,$aa,$aa,$6a,$2a,$aa
    !byte $a8,$ff,$ea,$a8,$ff,$fa,$a8,$0f,$ea,$a8,$02,$2a,$88,$0a,$8a,$2a
    !byte $02,$0a,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$00,$20
    !byte $a8,$80,$2a,$2a,$28,$2a,$aa,$a0,$2a,$6a,$aa,$aa,$a9,$a8,$2a,$aa
    !byte $a8,$ff,$aa,$a0,$ff,$fa,$a8,$3f,$aa,$a0,$02,$2a,$88,$2a,$28,$a8
    !byte $02,$0a,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$04,$00,$00,$68,$00,$40,$a4,$02,$80,$b2
    !byte $06,$46,$02,$48,$29,$00,$a8,$28,$00,$90,$30,$00,$30,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$10,$00,$10,$29,$00,$a0,$26,$01,$68,$82,$02
    !byte $c9,$80,$92,$02,$c0,$a8,$01,$00,$d8,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$41,$00,$00,$17,$00,$00
    !byte $37,$00,$0a,$be,$a0,$0a,$be,$a0,$0a,$be,$a0,$0f,$ff,$f0,$0f,$ff
    !byte $f0,$0a,$be,$a0,$0a,$be,$a0,$0a,$be,$a0,$0a,$be,$a0,$0a,$be,$a0
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$10,$00,$01,$01,$00,$40,$00,$57,$00,$00
    !byte $3f,$00,$0a,$be,$a0,$0a,$be,$a0,$0a,$be,$a0,$0f,$ff,$f0,$0f,$ff
    !byte $f0,$0a,$be,$a0,$0a,$be,$a0,$0a,$be,$a0,$0a,$be,$a0,$0a,$be,$a0
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$18,$00,$00,$18,$00,$00,$18,$00,$00
    !byte $18,$00,$00,$6a,$00,$0d,$aa,$b0,$1b,$eb,$e8,$1b,$eb,$e8,$0b,$eb
    !byte $e0,$0a,$aa,$a0,$02,$aa,$80,$01,$dd,$c0,$02,$aa,$80,$02,$aa,$80
    !byte $02,$aa,$80,$02,$aa,$80,$02,$82,$80,$02,$00,$80,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$18,$00,$00,$18,$00,$00,$18,$00,$00,$6a,$00,$00
    !byte $6a,$00,$05,$aa,$a0,$1e,$aa,$b8,$1b,$eb,$e8,$1b,$eb,$e8,$2b,$eb
    !byte $e8,$0a,$aa,$a0,$0a,$aa,$a0,$01,$dd,$c0,$02,$aa,$80,$02,$aa,$80
    !byte $02,$aa,$80,$02,$aa,$80,$02,$aa,$80,$06,$82,$a0,$08,$00,$20,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$18,$00,$00
    !byte $18,$00,$00,$28,$00,$0c,$28,$30,$17,$eb,$e8,$0b,$eb,$e0,$03,$eb
    !byte $c0,$02,$aa,$80,$00,$aa,$00,$01,$dd,$c0,$00,$aa,$00,$00,$aa,$00
    !byte $01,$82,$80,$02,$82,$80,$02,$00,$80,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$aa,$00,$02,$a6,$80,$0a,$be,$a0,$0a,$ff,$e0,$2b
    !byte $ff,$e8,$2b,$eb,$e8,$2f,$aa,$f8,$2f,$96,$f8,$2f,$96,$f8,$ae,$96
    !byte $7a,$2f,$56,$f8,$2f,$96,$f8,$2f,$aa,$f8,$2b,$eb,$e8,$2b,$ff,$e8
    !byte $0a,$ff,$a0,$0a,$fe,$e0,$02,$aa,$80,$00,$a6,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$aa,$00,$02,$aa,$80,$0a,$bd,$a0,$0a,$ff,$a0,$2b
    !byte $ff,$e8,$2b,$eb,$e8,$2f,$6a,$f8,$2f,$96,$f8,$2f,$96,$f8,$ae,$96
    !byte $ba,$2f,$96,$f8,$2f,$96,$f8,$2f,$aa,$f8,$2b,$eb,$68,$2b,$ff,$e8
    !byte $0a,$ff,$a0,$0a,$be,$a0,$02,$9b,$80,$00,$aa,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$ff,$ff,$ff,$cc,$cc,$cc,$84,$84
    !byte $84,$94,$a4,$94,$84,$84,$84,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
* = $5800
tree_screen:
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$67,$68
    !byte $69,$6a,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$6b,$6c
    !byte $6d,$6e,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$6f,$70
    !byte $71,$72,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$73,$74
    !byte $75,$76,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$43,$44,$48
    !byte $41,$46,$45,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$43,$44,$48,$42,$42
    !byte $40,$47,$42,$46,$45,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$43,$44,$48,$49,$41,$42,$49
    !byte $42,$41,$49,$48,$40,$46,$45,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$43,$44,$47,$49,$40
    !byte $48,$49,$40,$46,$45,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$43,$44,$41,$4e,$42,$41,$42
    !byte $41,$40,$41,$51,$41,$46,$45,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$43,$44,$49,$41,$47,$49,$48,$40,$49
    !byte $47,$40,$49,$48,$47,$49,$48,$46,$45,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$43,$44,$47,$42,$48,$42,$42,$41,$53,$55,$54
    !byte $55,$54,$56,$40,$41,$42,$42,$47,$48,$46,$45,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$43,$44,$41,$42,$48,$47,$41,$42
    !byte $41,$48,$47,$41,$48,$42,$46,$45,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$43,$44,$40,$42,$47,$40,$40,$42,$48,$42
    !byte $40,$42,$42,$41,$41,$47,$48,$40,$46,$45,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$43,$44,$40,$42,$49,$41,$48,$49,$42,$42,$49,$42
    !byte $48,$49,$41,$48,$49,$42,$42,$49,$48,$41,$46,$45,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$43,$44,$40,$48,$41,$47,$48,$40,$42,$42,$47,$48,$41,$41
    !byte $47,$41,$42,$41,$41,$48,$41,$41,$47,$42,$40,$48,$46,$45,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$4a,$4b
    !byte $4b,$4a,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$4c,$4b
    !byte $4b,$4c,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$4c,$4b
    !byte $4b,$4c,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$4c,$4b
    !byte $4b,$4c,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$4c,$4b
    !byte $4b,$4c,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20,$20
    !byte $61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61
    !byte $61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61,$61
    !byte $62,$62,$62,$62,$62,$62,$62,$62,$63,$62,$63,$62,$62,$62,$62,$62,$62,$62,$62,$62
    !byte $62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62
    !byte $62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$63,$63,$62
    !byte $62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62,$62
tree_colour:
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$07,$07
    !byte $07,$07,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$07,$07
    !byte $07,$07,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$07,$07
    !byte $07,$07,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$07,$07
    !byte $07,$07,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$0f
    !byte $08,$08,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$0f,$08,$08
    !byte $08,$0c,$08,$08,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$0f,$0a,$08,$08,$0b
    !byte $08,$08,$09,$0f,$08,$08,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$09,$0b,$08
    !byte $0f,$09,$08,$08,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$08,$0f,$08,$08,$08
    !byte $08,$08,$08,$0f,$08,$08,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$0a,$08,$09,$0b,$0f,$08,$09
    !byte $0c,$08,$0c,$0f,$0f,$0f,$0f,$08,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$0b,$08,$0f,$08,$08,$08,$09,$09,$09
    !byte $09,$09,$09,$08,$08,$08,$08,$0b,$0f,$08,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$08,$08,$0f,$0f,$08,$08
    !byte $08,$0f,$0a,$08,$0f,$08,$08,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$08,$08,$0a,$08,$08,$08,$0f,$08
    !byte $08,$08,$08,$08,$08,$0c,$0f,$08,$08,$08,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$08,$08,$0b,$08,$0f,$09,$08,$08,$0c,$08
    !byte $0f,$0f,$08,$0f,$0a,$08,$08,$0b,$0f,$08,$08,$08,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$08,$08,$08,$0f,$08,$0b,$0f,$08,$08,$08,$09,$0f,$08,$08
    !byte $0a,$08,$08,$08,$08,$0f,$08,$08,$0f,$08,$08,$0f,$08,$08,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$02,$02
    !byte $02,$02,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$02,$02
    !byte $02,$02,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$02,$02
    !byte $02,$02,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$02,$02
    !byte $02,$02,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$02,$02
    !byte $02,$02,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
    !byte $01,$03,$01,$01,$01,$01,$01,$03,$03,$03,$01,$01,$01,$01,$01,$01,$01,$01,$01,$01
    !byte $01,$03,$01,$01,$01,$01,$01,$03,$01,$01,$01,$01,$01,$01,$03,$01,$01,$01,$01,$01
    !byte $03,$01,$03,$03,$01,$01,$01,$03,$01,$01,$01,$01,$01,$01,$01,$01,$01,$01,$01,$01
    !byte $03,$01,$01,$01,$01,$03,$03,$01,$01,$01,$01,$01,$01,$01,$01,$03,$03,$01,$01,$01
    !byte $01,$01,$01,$01,$01,$01,$01,$01,$01,$01,$01,$01,$03,$01,$01,$03,$01,$01,$01,$01
    !byte $01,$01,$01,$01,$01,$03,$03,$03,$03,$01,$01,$01,$01,$01,$03,$01,$01,$01,$01,$01
LIGHT_COUNT = 24
light_lo:
    !byte $4a,$ed,$6f,$6c,$74,$89,$57,$1d,$18,$9f,$8c,$42,$c9,$29,$cf,$d2
    !byte $4f,$7c,$03,$91,$fc,$66,$20,$99
light_hi:
    !byte $da,$d9,$da,$da,$da,$da,$d9,$da,$da,$da,$da,$da,$d9,$d9,$d9,$d9
    !byte $d9,$d9,$d9,$da,$d9,$da,$da,$da
lightrow_lo:
    !byte $4a,$ed,$6f,$6c,$74,$89,$57,$1d,$18,$9f,$8c,$42,$c9,$29,$cf,$d2
    !byte $4f,$7c,$03,$91,$fc,$66,$20,$99
bauble_frames:
    !byte $66,$bd,$ef,$ff,$ff,$7e,$59,$95,$66,$95,$7d,$fb,$ff,$ff,$7d,$95
tinsel_frames:
    !byte $66,$d9,$b5,$7b,$9e,$67,$59,$95,$66,$9b,$6e,$7b,$b6,$e6,$59,$95
    !byte $67,$9e,$6d,$6d,$b6,$e6,$d9,$95,$e6,$b9,$75,$79,$9e,$6b,$5b,$95
tree_hw:
    !byte $00,$00,$08,$08,$08,$08,$0b,$13,$1b,$13,$1b,$23,$2b,$1f,$27,$2f
    !byte $37,$07,$07,$07,$07,$07,$00,$00,$00
pitch_lo:
    !byte $00,$2d,$4e,$71,$96,$be,$e7,$14,$42,$74,$a9,$e0,$1b,$5a,$9c,$e2
    !byte $2d,$7b,$cf,$27,$85,$e8,$51,$c1,$37,$b4,$38,$c4,$59,$f7,$9d,$4e
    !byte $0a,$d0,$a2,$81,$6d,$67,$70,$89,$b2,$ed,$3b,$9c,$13,$a0,$45,$02
    !byte $da,$ce,$e0,$11,$64,$da,$76,$39,$26,$40,$89,$04,$b4,$9c,$c0,$23
    !byte $c8,$b4,$eb,$72,$4c,$80,$12,$08,$68,$39,$80,$45,$90,$68,$d6,$e3
    !byte $99
pitch_hi:
    !byte $00,$02,$02,$02,$02,$02,$02,$03,$03,$03,$03,$03,$04,$04,$04,$04
    !byte $05,$05,$05,$06,$06,$06,$07,$07,$08,$08,$09,$09,$0a,$0a,$0b,$0c
    !byte $0d,$0d,$0e,$0f,$10,$11,$12,$13,$14,$15,$17,$18,$1a,$1b,$1d,$1f
    !byte $20,$22,$24,$27,$29,$2b,$2e,$31,$34,$37,$3a,$3e,$41,$45,$49,$4e
    !byte $52,$57,$5c,$62,$68,$6e,$75,$7c,$83,$8b,$93,$9c,$a5,$af,$b9,$c4
    !byte $d0
dir_slow_x:
    !byte $00,$03,$06,$08,$09,$08,$06,$03,$00,$fd,$fa,$f8,$f7,$f8,$fa,$fd
dir_slow_y:
    !byte $09,$08,$06,$03,$00,$fd,$fa,$f8,$f7,$f8,$fa,$fd,$00,$03,$06,$08
dir_fast_x:
    !byte $00,$05,$0a,$0d,$0e,$0d,$0a,$05,$00,$fb,$f6,$f3,$f2,$f3,$f6,$fb
dir_fast_y:
    !byte $0e,$0d,$0a,$05,$00,$fb,$f6,$f3,$f2,$f3,$f6,$fb,$00,$05,$0a,$0d
aim_slow:
    !byte $00,$01,$01,$02,$02,$03,$03,$04,$04,$05,$06,$06,$07,$07,$08,$08
    !byte $09
aim_fast:
    !byte $00,$01,$02,$03,$04,$04,$05,$06,$07,$08,$09,$0a,$0a,$0b,$0c,$0d
    !byte $0e
sine32:
    !byte $00,$02,$05,$07,$08,$0a,$0b,$0c,$0c,$0c,$0b,$0a,$08,$07,$05,$02
    !byte $00,$fe,$fb,$f9,$f8,$f6,$f5,$f4,$f4,$f4,$f5,$f6,$f8,$f9,$fb,$fe
song_title_0:
    !byte $29,$02,$2e,$02,$2e,$01,$30,$01,$2e,$01,$2c,$01,$2a,$02,$2a,$02
    !byte $2a,$02,$30,$02,$30,$01,$31,$01,$30,$01,$2e,$01,$2c,$02,$29,$02
    !byte $29,$02,$31,$02,$31,$01,$33,$01,$31,$01,$30,$01,$2e,$02,$2a,$02
    !byte $29,$01,$29,$01,$2a,$02,$30,$02,$2c,$02,$2e,$05,$00,$01,$00,$06
    !byte $ff
song_title_1:
    !byte $00,$02,$16,$02,$1d,$01,$00,$01,$1d,$01,$00,$01,$12,$02,$19,$01
    !byte $00,$01,$19,$01,$00,$01,$11,$02,$18,$01,$00,$01,$18,$01,$00,$01
    !byte $19,$02,$20,$01,$00,$01,$20,$01,$00,$01,$14,$02,$1b,$01,$00,$01
    !byte $1b,$01,$00,$01,$1b,$02,$22,$01,$00,$01,$22,$01,$00,$01,$11,$02
    !byte $18,$01,$00,$01,$18,$01,$00,$01,$16,$02,$1d,$01,$00,$01,$1d,$01
    !byte $00,$01,$00,$06,$ff
song_title_2:
    !byte $00,$02,$00,$02,$25,$01,$00,$01,$29,$01,$00,$01,$00,$02,$22,$01
    !byte $00,$01,$25,$01,$00,$01,$00,$02,$21,$01,$00,$01,$24,$01,$00,$01
    !byte $00,$02,$29,$01,$00,$01,$2c,$01,$00,$01,$00,$02,$24,$01,$00,$01
    !byte $27,$01,$00,$01,$00,$02,$2a,$01,$00,$01,$2e,$01,$00,$01,$00,$02
    !byte $21,$01,$00,$01,$24,$01,$00,$01,$00,$02,$25,$01,$00,$01,$29,$01
    !byte $00,$01,$00,$06,$ff
song_jingle_0:
    !byte $35,$02,$35,$02,$35,$04,$35,$02,$35,$02,$35,$04,$35,$02,$38,$02
    !byte $31,$03,$33,$01,$35,$08,$36,$02,$36,$02,$36,$03,$36,$01,$36,$02
    !byte $35,$02,$35,$02,$35,$01,$35,$01,$35,$02,$33,$02,$33,$02,$35,$02
    !byte $33,$04,$38,$04,$35,$02,$35,$02,$35,$04,$35,$02,$35,$02,$35,$04
    !byte $35,$02,$38,$02,$31,$03,$33,$01,$35,$08,$36,$02,$36,$02,$36,$03
    !byte $36,$01,$36,$02,$35,$02,$35,$02,$35,$01,$35,$01,$38,$02,$38,$02
    !byte $36,$02,$33,$02,$31,$07,$00,$01,$ff
song_jingle_1:
    !byte $19,$02,$14,$02,$19,$02,$14,$02,$19,$02,$14,$02,$19,$02,$14,$02
    !byte $19,$02,$14,$02,$19,$02,$14,$02,$19,$02,$14,$02,$19,$02,$14,$02
    !byte $12,$02,$19,$02,$12,$02,$19,$02,$12,$02,$19,$02,$12,$02,$19,$02
    !byte $19,$02,$14,$02,$19,$02,$14,$02,$14,$02,$1b,$02,$14,$02,$1b,$02
    !byte $19,$02,$14,$02,$19,$02,$14,$02,$19,$02,$14,$02,$19,$02,$14,$02
    !byte $19,$02,$14,$02,$19,$02,$14,$02,$19,$02,$14,$02,$19,$02,$14,$02
    !byte $12,$02,$19,$02,$12,$02,$19,$02,$12,$02,$19,$02,$12,$02,$19,$02
    !byte $14,$02,$1b,$02,$14,$02,$1b,$02,$19,$02,$14,$02,$19,$02,$14,$02
    !byte $ff
song_jingle_2:
    !byte $00,$02,$29,$01,$00,$01,$00,$02,$29,$01,$00,$01,$00,$02,$29,$01
    !byte $00,$01,$00,$02,$29,$01,$00,$01,$00,$02,$29,$01,$00,$01,$00,$02
    !byte $29,$01,$00,$01,$00,$02,$29,$01,$00,$01,$00,$02,$29,$01,$00,$01
    !byte $00,$02,$2e,$01,$00,$01,$00,$02,$2e,$01,$00,$01,$00,$02,$2e,$01
    !byte $00,$01,$00,$02,$2e,$01,$00,$01,$00,$02,$29,$01,$00,$01,$00,$02
    !byte $29,$01,$00,$01,$00,$02,$30,$01,$00,$01,$00,$02,$30,$01,$00,$01
    !byte $00,$02,$29,$01,$00,$01,$00,$02,$29,$01,$00,$01,$00,$02,$29,$01
    !byte $00,$01,$00,$02,$29,$01,$00,$01,$00,$02,$29,$01,$00,$01,$00,$02
    !byte $29,$01,$00,$01,$00,$02,$29,$01,$00,$01,$00,$02,$29,$01,$00,$01
    !byte $00,$02,$2e,$01,$00,$01,$00,$02,$2e,$01,$00,$01,$00,$02,$2e,$01
    !byte $00,$01,$00,$02,$2e,$01,$00,$01,$00,$02,$30,$01,$00,$01,$00,$02
    !byte $30,$01,$00,$01,$00,$02,$29,$01,$00,$01,$00,$02,$29,$01,$00,$01
    !byte $ff
song_fanfare_0:
    !byte $31,$01,$31,$01,$31,$01,$31,$03,$2d,$03,$2f,$03,$31,$02,$00,$01
    !byte $2f,$01,$31,$08,$35,$01,$35,$01,$35,$01,$35,$03,$31,$03,$33,$03
    !byte $35,$02,$00,$01,$33,$01,$35,$03,$38,$03,$3d,$0c,$00,$12,$ff
song_fanfare_1:
    !byte $19,$04,$19,$04,$1e,$04,$20,$04,$19,$04,$19,$04,$14,$04,$19,$04
    !byte $19,$04,$19,$04,$14,$04,$19,$0c,$00,$14,$ff
song_fanfare_2:
    !byte $00,$04,$29,$02,$2c,$02,$00,$04,$2a,$02,$2e,$02,$00,$04,$29,$02
    !byte $2c,$02,$00,$04,$27,$02,$30,$02,$00,$04,$29,$02,$2c,$02,$00,$08
    !byte $00,$04,$31,$02,$35,$02,$00,$04,$35,$02,$38,$02,$2c,$0c,$ff
song_gameover_0:
    !byte $35,$04,$34,$04,$33,$04,$32,$08,$31,$04,$30,$04,$2f,$04,$2e,$10
    !byte $ff
song_gameover_1:
    !byte $22,$06,$1e,$06,$1b,$06,$1d,$06,$16,$10,$00,$08,$ff
song_gameover_2:
    !byte $00,$04,$25,$02,$00,$02,$00,$04,$24,$02,$00,$02,$00,$04,$22,$02
    !byte $00,$02,$00,$04,$21,$02,$00,$02,$00,$10,$ff
song_lo: !byte <song_title_0,<song_jingle_0,<song_fanfare_0,<song_gameover_0,<song_title_1,<song_jingle_1,<song_fanfare_1,<song_gameover_1,<song_title_2,<song_jingle_2,<song_fanfare_2,<song_gameover_2
song_hi: !byte >song_title_0,>song_jingle_0,>song_fanfare_0,>song_gameover_0,>song_title_1,>song_jingle_1,>song_fanfare_1,>song_gameover_1,>song_title_2,>song_jingle_2,>song_fanfare_2,>song_gameover_2
