require 'open3'
if ARGV.include?('--app')
  require 'socket'
  require 'timeout'
  require 'json'
  Timeout.timeout(5) do
    peer = TCPSocket.new('127.0.0.1', 9958)
    begin
      peer.write("SETUP /projection HTTP/1.1\r\nSession: acceptance\r\n\r\n")
      header = +''
      header << peer.read(1) until header.end_with?("\r\n\r\n")
      abort 'FAIL: installed app handshake' unless header.start_with?('NVA 200 OK')
      action = 'GetVolume'
      peer.write([0xe0, 3, 1].pack('CCN') + [1, 3].pack('CC') + 'dmC' + [action.bytesize].pack('C') + action + [2].pack('N') + '{}')
      abort 'FAIL: installed app reply header' unless peer.read(6).unpack('CCN') == [0xc0, 1, 2]
      size = peer.read(4).unpack1('N')
      abort 'FAIL: installed app reply size' unless size <= 1_048_576
      abort 'FAIL: installed app volume reply' unless JSON.parse(peer.read(size))['volume'] == 30
    ensure
      peer.close
    end
  end
  puts 'PASS: installed app NVA handshake and MainActor GetVolume reply'
  exit
end
root = File.expand_path('..', __dir__)
output, status = Open3.capture2e('swift', 'test', '--package-path', "#{root}/Packages/BiliNetwork")
puts output
abort 'FAIL: production NIO network regression' unless status.success?
puts 'PASS: production HTTP/NVA parsing, ordered writes, shutdown, reconnect and output bounds'
