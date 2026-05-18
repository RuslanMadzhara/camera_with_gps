#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint camera_with_gps.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'camera_with_gps'
  s.version          = '2.5.0'
  s.summary          = 'A Flutter plugin for capturing photos with embedded GPS metadata.'
  s.description      = <<-DESC
A Flutter plugin that opens a full-screen camera UI and embeds the current GPS
coordinates into the captured photo's EXIF metadata. Includes flash control,
camera switching, aspect-ratio toggling, gallery picking, and specialized
handling for Samsung Galaxy S series devices.
                       DESC
  s.homepage         = 'https://github.com/RuslanMadzhara/camera_with_gps'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Ruslan Madzhara' => 'r.madzhara@adus.tech' }
  s.source           = { :http => 'https://github.com/RuslanMadzhara/camera_with_gps' }
  s.source_files = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '12.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'camera_with_gps_privacy' => ['Resources/PrivacyInfo.xcprivacy']}
end
