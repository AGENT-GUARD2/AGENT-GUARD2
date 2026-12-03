from main import lambda_handler


def test_mock_handler():
    assert lambda_handler({}, None) == {"statusCode": 200, "body": "mock"}
