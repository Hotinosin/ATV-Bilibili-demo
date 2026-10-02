//
//  Logger.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/12/9.
//

import CocoaLumberjackSwift
import Foundation
import Synchronization

class Logger {
    private static let fileLogger = Mutex(DDFileLogger())
    static func setup() {
        DDLog.add(DDOSLogger.sharedInstance)
        let dataFormatter = DateFormatter()
        dataFormatter.setLocalizedDateFormatFromTemplate("YYYY/MM/dd HH:mm:ss:SSS")
        fileLogger.withLock { logger in
            logger.logFormatter = DDLogFileFormatterDefault(dateFormatter: dataFormatter)
            logger.rollingFrequency = 60 * 60 * 24 // 24 hours
            logger.logFileManager.maximumNumberOfLogFiles = 2
            logger.doNotReuseLogFiles = true
            logger.maximumFileSize = 1024 * 1024 * 5
            DDLog.add(logger)
        }
    }

    static func debug(_ message: @autoclosure () -> DDLogMessageFormat,
                      file: StaticString = #file,
                      function: StaticString = #function,
                      line: UInt = #line)
    {
        DDLogDebug(message(), file: file, function: function, line: line)
    }

    static func info(_ message: @autoclosure () -> DDLogMessageFormat,
                     file: StaticString = #file,
                     function: StaticString = #function,
                     line: UInt = #line)
    {
        DDLogInfo(message(), file: file, function: function, line: line)
    }

    static func warn(_ message: @autoclosure () -> DDLogMessageFormat,
                     file: StaticString = #file,
                     function: StaticString = #function,
                     line: UInt = #line)
    {
        DDLogWarn(message(), file: file, function: function, line: line)
    }

    static func warn(_ error: Any,
                     file: StaticString = #file,
                     function: StaticString = #function,
                     line: UInt = #line)
    {
        DDLogWarn("\(error)", file: file, function: function, line: line)
    }

    static func latestLogPath() -> String? {
        fileLogger.withLock { $0.logFileManager.sortedLogFilePaths.first }
    }

    static func oldestLogPath() -> String? {
        fileLogger.withLock { $0.logFileManager.sortedLogFilePaths.last }
    }
}
