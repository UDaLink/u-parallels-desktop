// SPDX-License-Identifier: Apache-2.0

import Foundation

/// `autounattend.xml` template. Kept as a Swift string so both the app and the
/// CLI can render it without resource-bundle lookup.
enum AnswerTemplate {
    static let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <unattend xmlns="urn:schemas-microsoft-com:unattend">
            <settings pass="windowsPE">
                <component name="Microsoft-Windows-International-Core-WinPE" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
                    <SetupUILanguage>
                        <UILanguage>zh-CN</UILanguage>
                    </SetupUILanguage>
                    <InputLocale>0804:00000804</InputLocale>
                    <SystemLocale>zh-CN</SystemLocale>
                    <UILanguage>zh-CN</UILanguage>
                    <UserLocale>zh-CN</UserLocale>
                </component>
                <component name="Microsoft-Windows-Setup" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
                    <RunSynchronous>
                        <RunSynchronousCommand wcm:action="add">
                            <Order>1</Order>
                            <Description>Bypass TPM check</Description>
                            <Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v BypassTPMCheck /t REG_DWORD /d 1 /f</Path>
                        </RunSynchronousCommand>
                        <RunSynchronousCommand wcm:action="add">
                            <Order>2</Order>
                            <Description>Bypass Secure Boot check</Description>
                            <Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v BypassSecureBootCheck /t REG_DWORD /d 1 /f</Path>
                        </RunSynchronousCommand>
                        <RunSynchronousCommand wcm:action="add">
                            <Order>3</Order>
                            <Description>Bypass RAM check</Description>
                            <Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v BypassRAMCheck /t REG_DWORD /d 1 /f</Path>
                        </RunSynchronousCommand>
                        <RunSynchronousCommand wcm:action="add">
                            <Order>4</Order>
                            <Description>Bypass CPU check</Description>
                            <Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v BypassCPUCheck /t REG_DWORD /d 1 /f</Path>
                        </RunSynchronousCommand>
                        <RunSynchronousCommand wcm:action="add">
                            <Order>5</Order>
                            <Description>Bypass storage check</Description>
                            <Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v BypassStorageCheck /t REG_DWORD /d 1 /f</Path>
                        </RunSynchronousCommand>
                    </RunSynchronous>
                    <!-- 安装源盘（NVMe）是磁盘 0，virtio-blk 目标盘是磁盘 1。 -->
                    <DiskConfiguration>
                        <Disk wcm:action="add">
                            <DiskID>1</DiskID>
                            <WillWipeDisk>true</WillWipeDisk>
                            <CreatePartitions>
                                <CreatePartition wcm:action="add">
                                    <Order>1</Order>
                                    <Type>EFI</Type>
                                    <Size>100</Size>
                                </CreatePartition>
                                <CreatePartition wcm:action="add">
                                    <Order>2</Order>
                                    <Type>MSR</Type>
                                    <Size>16</Size>
                                </CreatePartition>
                                <CreatePartition wcm:action="add">
                                    <Order>3</Order>
                                    <Type>Primary</Type>
                                    <Extend>true</Extend>
                                </CreatePartition>
                            </CreatePartitions>
                            <ModifyPartitions>
                                <ModifyPartition wcm:action="add">
                                    <Order>1</Order>
                                    <PartitionID>1</PartitionID>
                                    <Format>FAT32</Format>
                                    <Label>System</Label>
                                </ModifyPartition>
                                <ModifyPartition wcm:action="add">
                                    <Order>2</Order>
                                    <PartitionID>2</PartitionID>
                                </ModifyPartition>
                                <ModifyPartition wcm:action="add">
                                    <Order>3</Order>
                                    <PartitionID>3</PartitionID>
                                    <Format>NTFS</Format>
                                    <Label>Windows</Label>
                                </ModifyPartition>
                            </ModifyPartitions>
                        </Disk>
                        <WillShowUI>OnError</WillShowUI>
                    </DiskConfiguration>
                    <ImageInstall>
                        <OSImage>
                            <InstallTo>
                                <DiskID>1</DiskID>
                                <PartitionID>3</PartitionID>
                            </InstallTo>
                            <WillShowUI>OnError</WillShowUI>
                        </OSImage>
                    </ImageInstall>
                    <UserData>
                        <AcceptEula>true</AcceptEula>
                        <ProductKey>
                            <Key>VK7JG-NPHTM-C97JM-9MPGT-3V66T</Key>
                            <WillShowUI>Never</WillShowUI>
                        </ProductKey>
                    </UserData>
                </component>
                <component name="Microsoft-Windows-PnpCustomizationsWinPE" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
                    <DriverPaths>
        {{DRIVER_PATHS}}
                    </DriverPaths>
                </component>
            </settings>
            <settings pass="specialize">
                <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
                    <ComputerName>{{COMPUTER_NAME}}</ComputerName>
                    <TimeZone>China Standard Time</TimeZone>
                    <RegisteredOwner>{{USER_NAME}}</RegisteredOwner>
                    <RegisteredOrganization>U Parallels Desktop</RegisteredOrganization>
                </component>
            </settings>
            <settings pass="oobeSystem">
                <component name="Microsoft-Windows-International-Core" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
                    <InputLocale>0804:00000804</InputLocale>
                    <SystemLocale>zh-CN</SystemLocale>
                    <UILanguage>zh-CN</UILanguage>
                    <UserLocale>zh-CN</UserLocale>
                </component>
                <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
                    <OOBE>
                        <HideEULAPage>true</HideEULAPage>
                        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
                        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
                        <ProtectYourPC>3</ProtectYourPC>
                    </OOBE>
                    <UserAccounts>
                        <LocalAccounts>
                            <LocalAccount wcm:action="add">
                                <Name>{{USER_NAME}}</Name>
                                <DisplayName>{{USER_NAME}}</DisplayName>
                                <Group>Administrators</Group>
                                <Password>
                                    <Value>{{USER_PASSWORD}}</Value>
                                    <PlainText>true</PlainText>
                                </Password>
                            </LocalAccount>
                        </LocalAccounts>
                    </UserAccounts>
                    <AutoLogon>
                        <Password>
                            <Value>{{USER_PASSWORD}}</Value>
                            <PlainText>true</PlainText>
                        </Password>
                        <Enabled>true</Enabled>
                        <LogonCount>1</LogonCount>
                        <Username>{{USER_NAME}}</Username>
                    </AutoLogon>
                    <FirstLogonCommands>
                        <SynchronousCommand wcm:action="add">
                            <Order>1</Order>
                            <Description>Install U Tools</Description>
                            <CommandLine>cmd /c for %i in (D E F G H I) do @if exist %i:\\utools\\uinstall.cmd call %i:\\utools\\uinstall.cmd</CommandLine>
                        </SynchronousCommand>
                    </FirstLogonCommands>
                </component>
            </settings>
        </unattend>
        """

    static func render(
        configuration: VMConfiguration,
        driverFamilies: [String]
    ) -> String {
        let computerName = "U-" + configuration.id.uuidString.prefix(6).uppercased()
        var paths: [String] = []
        var keyValue = 1
        for drive in ["D", "E", "F", "G"] {
            for family in driverFamilies {
                paths.append(
                    """
                                            <PathAndCredentials wcm:action="add" wcm:keyValue="\(keyValue)">
                                                <Path>\(drive):\\drivers\\\(family)\\w11\\ARM64</Path>
                                            </PathAndCredentials>
                    """
                )
                keyValue += 1
            }
        }

        return
            xml
            .replacingOccurrences(of: "{{COMPUTER_NAME}}", with: computerName)
            .replacingOccurrences(of: "{{USER_NAME}}", with: "U")
            .replacingOccurrences(of: "{{USER_PASSWORD}}", with: "U")
            .replacingOccurrences(of: "{{DRIVER_PATHS}}", with: paths.joined(separator: "\n"))
    }
}
