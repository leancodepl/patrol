# Records the Windows desktop with ffmpeg while a test runs. Dot-source this
# file in the step that runs the test and wrap the test with
# Start-ScreenRecording and Stop-ScreenRecording. ffmpeg has to live in the
# same step: started in an earlier step, it stops recording after a few
# seconds. Recording is best effort: without ffmpeg the test still runs.

function Start-ScreenRecording([string] $Name) {
  if (-not $env:FFMPEG_EXE) { return $null }
  try {
    $dir = Join-Path $env:RUNNER_TEMP 'recording'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    # Fragmented MP4 with a keyframe every second stays playable after
    # ffmpeg is killed, which is the only reliable way to stop it here.
    $ffmpegArgs = @(
      '-y', '-nostdin', '-loglevel', 'info', '-stats_period', '5',
      '-f', 'gdigrab', '-framerate', '15', '-i', 'desktop',
      '-vf', 'scale=trunc(iw/2)*2:trunc(ih/2)*2',
      '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', '-g', '15',
      '-movflags', '+frag_keyframe+empty_moov+default_base_moof',
      (Join-Path $dir "$Name.mp4")
    )
    return Start-Process -FilePath $env:FFMPEG_EXE -ArgumentList $ffmpegArgs -WindowStyle Hidden -PassThru `
      -RedirectStandardOutput (Join-Path $dir "$Name.ffmpeg.out.log") `
      -RedirectStandardError (Join-Path $dir "$Name.ffmpeg.log")
  } catch {
    Write-Host "::warning::Could not start the screen recording: $_"
    return $null
  }
}

function Stop-ScreenRecording($Process) {
  if (-not $Process) { return }
  if ($Process.HasExited) {
    Write-Host "::warning::ffmpeg exited before the test finished (exit code $($Process.ExitCode)), the recording is incomplete"
    return
  }
  Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
  $Process.WaitForExit(30000) | Out-Null
}
