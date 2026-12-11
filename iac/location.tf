resource "aws_location_route_calculator" "rutas" {
  calculator_name = "${var.project}-${var.environment}-rutas"
  data_source     = "Esri"
}

resource "aws_iam_role_policy" "cotizar_rutas" {
  name = "calcular-rutas"
  role = aws_iam_role.lambda["cotizar"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["geo:CalculateRoute"]
      Resource = aws_location_route_calculator.rutas.calculator_arn
    }]
  })
}