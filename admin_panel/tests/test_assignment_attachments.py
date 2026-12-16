from assignment_attachments import decode_attachment_chunks, encode_attachment


def test_encode_and_decode_multiple_chunk_file():
    content = bytes(range(256)) * 5000
    metadata, chunks = encode_attachment("bukti.jpg", content)
    assert metadata["name"] == "bukti.jpg"
    assert metadata["sizeBytes"] == len(content)
    assert len(chunks) > 1
    assert decode_attachment_chunks(chunks) == content


def test_reject_unsupported_extension():
    try:
        encode_attachment("program.exe", b"abc")
    except ValueError as error:
        assert "Format file" in str(error)
    else:
        raise AssertionError("Format tidak didukung harus ditolak")


def test_reject_file_over_five_megabytes():
    try:
        encode_attachment("large.pdf", b"x" * (5 * 1024 * 1024 + 1))
    except ValueError as error:
        assert "5 MB" in str(error)
    else:
        raise AssertionError("File di atas 5 MB harus ditolak")


def test_reject_missing_chunk():
    try:
        decode_attachment_chunks([{"index": 0, "data": "YQ=="}, {"index": 2, "data": "Yg=="}])
    except ValueError as error:
        assert "tidak lengkap" in str(error)
    else:
        raise AssertionError("Potongan hilang harus ditolak")
