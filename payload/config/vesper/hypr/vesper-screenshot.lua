-- Print Screen shows the three capture modes.
hl.bind("Print", hl.dsp.exec_cmd("vesper-ipc call glass screenshot"))
hl.bind("SHIFT + Print", hl.dsp.exec_cmd("vesper-ipc call glass screenshotArea"))
hl.bind("ALT + Print", hl.dsp.exec_cmd("vesper-ipc call glass screenshotWindow"))
hl.bind("CTRL + Print", hl.dsp.exec_cmd("vesper-ipc call glass screenshotScreen"))
hl.layer_rule({ name="vesper-area-capture", match={namespace="vesper-capture"}, no_anim=true })
