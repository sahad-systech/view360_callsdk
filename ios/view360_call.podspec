Pod::Spec.new do |s|
  s.name             = 'view360_call'
  s.version          = '0.0.1'
  s.summary          = 'Native iOS support (PushKit / CallKit) for the View360 call SDK.'
  s.description      = <<-DESC
Registers for VoIP pushes, reports every push to CallKit, and bridges the
CallKit-activated audio session to WebRTC, so the host AppDelegate only has to
subclass View360CallAppDelegate.
                       DESC
  s.homepage         = 'https://github.com/sahad-systech/view360_callsdk'
  s.license          = { :type => 'Proprietary' }
  s.author           = { 'View360' => 'support@view360.example' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.dependency 'flutter_callkit_incoming'
  s.frameworks       = 'PushKit', 'CallKit', 'AVFoundation'
  s.platform         = :ios, '13.0'
  s.swift_version    = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
