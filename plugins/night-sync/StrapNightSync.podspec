Pod::Spec.new do |s|
  s.name = 'StrapNightSync'
  s.version = '1.0.0'
  s.summary = 'Overnight background history download for Strap HR'
  s.license = 'MIT'
  s.homepage = 'https://github.com/Clauderepo123/strap-app'
  s.author = 'Strap HR'
  s.source = { :git => 'https://github.com/Clauderepo123/strap-app.git', :tag => s.version.to_s }
  s.source_files = 'ios/Plugin/**/*.{swift,h,m}'
  s.ios.deployment_target = '14.0'
  s.dependency 'Capacitor'
  s.swift_version = '5.1'
end
