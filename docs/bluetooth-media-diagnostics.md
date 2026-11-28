# 蓝牙媒体控制诊断

本功能记录 AVAudioSession.outputVolume KVO、音频路由变化、应用前后台状态，以及 iOS 实际投递到本应用 MPRemoteCommandCenter 的 play、pause、togglePlayPause、stop、nextTrack、previousTrack、seekForward、seekBackward 命令（寻位事件只标注开始/结束，不冒充手把长按时长）。同时保留窗口收到的 UIKit remoteControl 事件和原有亿连/物理按键日志。

不请求成为 Now Playing，不设置媒体元数据、不修改命令 isEnabled、不主动激活或修改音频会话、不改变音量、不转发或执行学习动作。若系统将命令投递给本应用，诊断处理器仅记录并返回 noActionableNowPlayingItem；这不是全局监听，也不保证把命令交给别的应用。停止诊断仅移除自己注册的目标。

音量变化不是原始按键：可能来自车机、手机侧键、控制中心、应用或路由切换，音量到达上下限后重复按键可能没有变化，不能据此生成 code/type 或判断短按/长按。路由只表示音频输出，不证明 BLE HID 连接。日志不包含设备名称、蓝牙地址、歌曲标题或其它应用的信息。

测试保持 App 前台，蓝牙连接车机，音量先处于中间位置。分别短按上下、长按上下并记住顺序，接着进入学习窗口重复。另做一轮断开车机蓝牙但保留 Wi-Fi 的对照。导出日志搜索“媒体诊断”“系统物理按键”“按键学习”。当前音乐应用拥有播放控制时，切歌命令可能完全不会到达本应用，这是系统分发限制；不能把没有回调解释为车机没有发送。
