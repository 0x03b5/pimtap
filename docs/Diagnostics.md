# PimTap 闪退排查与调试符号

## 调试符号归档

每次运行 `./scripts/package.sh`，脚本都会在替换旧应用前核对签名包内主程序和 `PimTap.dSYM` 的全部架构、Mach-O UUID 以及调试信息。校验或保存失败时停止打包，保留原应用。默认保存到当前开发者的 `~/Library/Developer/PimTap/Symbols/PimTap-版本-构建号-架构-UUID/PimTap.dSYM`。可用 `PIMTAP_DSYM_DIR` 指定其他私有目录，不能放在应用包或公开发布目录内。同一构建重复打包会复用已验证的归档，UUID 不同的构建分别保存。本机归档不会随清理构建目录而删除。

标签构建和手动运行还会生成单独的 `PimTap-…dSYM-…` Actions 产物，申请保留 90 天，实际期限受仓库策略限制。工作流使用[归档公钥](../.github/dsym-recipient.pem)加密，只上传 `.aea`。符号文件可能包含开发机路径，请勿将符号产物附到公开 Release 上。需要长期保留时，在产物到期前下载并备份。

**备份解密私钥。** 配对的 `~/Library/Developer/PimTap/SymbolKeys/recipient.pem` 只保存在发布者本机。请单独做加密备份，勿提交到仓库或上传至 CI。它和在线更新签名密钥用途不同。私钥丢失后无法解密已有归档。其他发布者使用自己的仓库时，应先用自己的密钥对替换归档公钥。轮换公钥后保留旧私钥，以便处理历史版本。

下载并解开对应的 Actions 产物，在 Mac 上把其中的 `.aea` 解到全新目录。下面的命令将恢复的文件交给[崩溃解析脚本](../scripts/symbolicate.sh)，脚本只处理与该构建匹配的帧。

```sh
umask 077
restore=$(mktemp -d)
aa extract -i /path/to/symbols.aea -recipient-priv "$HOME/Library/Developer/PimTap/SymbolKeys/recipient.pem" -d "$restore"
./scripts/symbolicate.sh /path/to/report.txt "$restore"/PimTap-*/PimTap.dSYM
```
