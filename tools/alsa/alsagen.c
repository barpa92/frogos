/* alsagen: costanti e campi delle strutture di ALSA (da <sound/asound.h>)
   per src/alsa.inc.  cc -o alsagen alsagen.c && ./alsagen > ../../src/alsa.inc */
#include <stdio.h>
#include <stddef.h>
#include <sys/ioctl.h>
#include <time.h>
#include <sound/asound.h>
#define K(n) printf("%-28s equ 0x%lX\n", #n, (unsigned long)(unsigned)(n))
#define O(s, f, n) printf("%-28s equ %zu\n", #n, offsetof(struct s, f))
#define Z(s, n) printf("%-28s equ %zu\n", #n, sizeof(struct s))
int main(void) {
    printf("; generato da tools/alsa/alsagen.c: non modificare a mano\n");
    K(SNDRV_PCM_IOCTL_PVERSION); K(SNDRV_PCM_IOCTL_INFO); K(SNDRV_PCM_IOCTL_TSTAMP);
    K(SNDRV_PCM_IOCTL_TTSTAMP); K(SNDRV_PCM_IOCTL_USER_PVERSION); K(SNDRV_PCM_IOCTL_HW_REFINE);
    K(SNDRV_PCM_IOCTL_HW_PARAMS); K(SNDRV_PCM_IOCTL_HW_FREE); K(SNDRV_PCM_IOCTL_SW_PARAMS);
    K(SNDRV_PCM_IOCTL_STATUS); K(SNDRV_PCM_IOCTL_DELAY); K(SNDRV_PCM_IOCTL_HWSYNC);
    K(SNDRV_PCM_IOCTL_SYNC_PTR); K(SNDRV_PCM_IOCTL_STATUS_EXT); K(SNDRV_PCM_IOCTL_CHANNEL_INFO);
    K(SNDRV_PCM_IOCTL_PREPARE); K(SNDRV_PCM_IOCTL_RESET); K(SNDRV_PCM_IOCTL_START);
    K(SNDRV_PCM_IOCTL_DROP); K(SNDRV_PCM_IOCTL_DRAIN); K(SNDRV_PCM_IOCTL_PAUSE);
    K(SNDRV_PCM_IOCTL_REWIND); K(SNDRV_PCM_IOCTL_RESUME); K(SNDRV_PCM_IOCTL_XRUN);
    K(SNDRV_PCM_IOCTL_FORWARD); K(SNDRV_PCM_IOCTL_WRITEI_FRAMES); K(SNDRV_PCM_IOCTL_LINK);
    K(SNDRV_PCM_IOCTL_UNLINK); K(SNDRV_PCM_IOCTL_READI_FRAMES); K(SNDRV_PCM_IOCTL_WRITEN_FRAMES);
    K(SNDRV_CTL_IOCTL_PVERSION); K(SNDRV_CTL_IOCTL_CARD_INFO); K(SNDRV_CTL_IOCTL_ELEM_LIST);
    K(SNDRV_CTL_IOCTL_ELEM_INFO); K(SNDRV_CTL_IOCTL_ELEM_READ); K(SNDRV_CTL_IOCTL_ELEM_WRITE);
    K(SNDRV_CTL_IOCTL_SUBSCRIBE_EVENTS); K(SNDRV_CTL_IOCTL_PCM_NEXT_DEVICE);
    K(SNDRV_CTL_IOCTL_PCM_INFO); K(SNDRV_CTL_IOCTL_PCM_PREFER_SUBDEVICE);
    K(SNDRV_CTL_IOCTL_POWER_STATE); K(SNDRV_CTL_IOCTL_TLV_READ); K(SNDRV_CTL_IOCTL_ELEM_LOCK);
    K(SNDRV_CTL_IOCTL_ELEM_UNLOCK); K(SNDRV_CTL_IOCTL_RAWMIDI_NEXT_DEVICE);
    K(SNDRV_CTL_IOCTL_HWDEP_NEXT_DEVICE); K(SNDRV_CTL_IOCTL_UMP_NEXT_DEVICE);
    K(SNDRV_PCM_VERSION); K(SNDRV_CTL_VERSION);
    K(SNDRV_PCM_MMAP_OFFSET_STATUS); K(SNDRV_PCM_MMAP_OFFSET_CONTROL);
    /* hw_params */
    O(snd_pcm_hw_params, flags, HWP_FLAGS); O(snd_pcm_hw_params, masks, HWP_MASKS);
    O(snd_pcm_hw_params, intervals, HWP_INTERVALS); O(snd_pcm_hw_params, rmask, HWP_RMASK);
    O(snd_pcm_hw_params, cmask, HWP_CMASK); O(snd_pcm_hw_params, info, HWP_INFO);
    O(snd_pcm_hw_params, msbits, HWP_MSBITS); O(snd_pcm_hw_params, rate_num, HWP_RATE_NUM);
    O(snd_pcm_hw_params, rate_den, HWP_RATE_DEN); O(snd_pcm_hw_params, fifo_size, HWP_FIFO);
    Z(snd_pcm_hw_params, HWP_SIZE); Z(snd_mask, MASK_SIZE); Z(snd_interval, IVAL_SIZE);
    /* sw_params */
    O(snd_pcm_sw_params, tstamp_mode, SWP_TSTAMP_MODE); O(snd_pcm_sw_params, avail_min, SWP_AVAIL_MIN);
    O(snd_pcm_sw_params, start_threshold, SWP_START); O(snd_pcm_sw_params, stop_threshold, SWP_STOP);
    O(snd_pcm_sw_params, silence_threshold, SWP_SIL_THR); O(snd_pcm_sw_params, silence_size, SWP_SIL_SIZE);
    O(snd_pcm_sw_params, boundary, SWP_BOUNDARY); O(snd_pcm_sw_params, proto, SWP_PROTO);
    O(snd_pcm_sw_params, tstamp_type, SWP_TSTAMP_TYPE); Z(snd_pcm_sw_params, SWP_SIZE);
    /* info */
    O(snd_pcm_info, device, PI_DEVICE); O(snd_pcm_info, subdevice, PI_SUBDEVICE);
    O(snd_pcm_info, stream, PI_STREAM); O(snd_pcm_info, card, PI_CARD); O(snd_pcm_info, id, PI_ID);
    O(snd_pcm_info, name, PI_NAME); O(snd_pcm_info, subname, PI_SUBNAME);
    O(snd_pcm_info, subdevices_count, PI_SUBCOUNT); O(snd_pcm_info, subdevices_avail, PI_SUBAVAIL);
    Z(snd_pcm_info, PI_SIZE);
    /* status */
    O(snd_pcm_status, state, ST_STATE); O(snd_pcm_status, trigger_tstamp, ST_TRIGGER);
    O(snd_pcm_status, tstamp, ST_TSTAMP); O(snd_pcm_status, appl_ptr, ST_APPL);
    O(snd_pcm_status, hw_ptr, ST_HW); O(snd_pcm_status, delay, ST_DELAY);
    O(snd_pcm_status, avail, ST_AVAIL); O(snd_pcm_status, avail_max, ST_AVAIL_MAX);
    O(snd_pcm_status, audio_tstamp_data, ST_ATS_DATA); Z(snd_pcm_status, ST_SIZE);
    /* mmap status/control, sync_ptr */
    O(snd_pcm_mmap_status, state, MS_STATE); O(snd_pcm_mmap_status, hw_ptr, MS_HW);
    O(snd_pcm_mmap_status, tstamp, MS_TSTAMP); Z(snd_pcm_mmap_status, MS_SIZE);
    O(snd_pcm_mmap_control, appl_ptr, MC_APPL); O(snd_pcm_mmap_control, avail_min, MC_AVAIL_MIN);
    O(snd_pcm_sync_ptr, flags, SP_FLAGS); O(snd_pcm_sync_ptr, s, SP_S); O(snd_pcm_sync_ptr, c, SP_C);
    Z(snd_pcm_sync_ptr, SP_SIZE);
    K(SNDRV_PCM_SYNC_PTR_HWSYNC); K(SNDRV_PCM_SYNC_PTR_APPL); K(SNDRV_PCM_SYNC_PTR_AVAIL_MIN);
    /* channel info, xferi */
    O(snd_pcm_channel_info, channel, CI_CHANNEL); O(snd_pcm_channel_info, offset, CI_OFFSET);
    O(snd_pcm_channel_info, first, CI_FIRST); O(snd_pcm_channel_info, step, CI_STEP);
    Z(snd_pcm_channel_info, CI_SIZE);
    O(snd_xferi, result, XF_RESULT); O(snd_xferi, buf, XF_BUF); O(snd_xferi, frames, XF_FRAMES);
    /* control */
    O(snd_ctl_card_info, card, CC_CARD); O(snd_ctl_card_info, id, CC_ID);
    O(snd_ctl_card_info, driver, CC_DRIVER); O(snd_ctl_card_info, name, CC_NAME);
    O(snd_ctl_card_info, longname, CC_LONGNAME); O(snd_ctl_card_info, mixername, CC_MIXERNAME);
    O(snd_ctl_card_info, components, CC_COMPONENTS); Z(snd_ctl_card_info, CC_SIZE);
    O(snd_ctl_elem_id, numid, EI_NUMID); O(snd_ctl_elem_id, iface, EI_IFACE);
    O(snd_ctl_elem_id, device, EI_DEVICE); O(snd_ctl_elem_id, subdevice, EI_SUBDEVICE);
    O(snd_ctl_elem_id, name, EI_NAME); O(snd_ctl_elem_id, index, EI_INDEX); Z(snd_ctl_elem_id, EI_SIZE);
    O(snd_ctl_elem_list, offset, EL_OFFSET); O(snd_ctl_elem_list, space, EL_SPACE);
    O(snd_ctl_elem_list, used, EL_USED); O(snd_ctl_elem_list, count, EL_COUNT);
    O(snd_ctl_elem_list, pids, EL_PIDS); Z(snd_ctl_elem_list, EL_SIZE);
    O(snd_ctl_elem_info, id, EF_ID); O(snd_ctl_elem_info, type, EF_TYPE);
    O(snd_ctl_elem_info, access, EF_ACCESS); O(snd_ctl_elem_info, count, EF_COUNT);
    O(snd_ctl_elem_info, owner, EF_OWNER); O(snd_ctl_elem_info, value, EF_VALUE);
    Z(snd_ctl_elem_info, EF_SIZE);
    O(snd_ctl_elem_value, id, EV_ID); O(snd_ctl_elem_value, value, EV_VALUE);
    Z(snd_ctl_elem_value, EV_SIZE);
    return 0;
}
