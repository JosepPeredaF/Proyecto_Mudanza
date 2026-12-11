resource "aws_sqs_queue" "gps_dlq" {
  name                      = "${var.project}-${var.environment}-gps-dlq"
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "gps" {
  name                       = "${var.project}-${var.environment}-gps"
  sqs_managed_sse_enabled    = true
  visibility_timeout_seconds = 60

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.gps_dlq.arn
    maxReceiveCount     = 3
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "gps_dlq" {
  queue_url = aws_sqs_queue.gps_dlq.id

  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.gps.arn]
  })
}