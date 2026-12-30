output "instancia_id" {
  value = module.ec2.id
}

output "nlb_dns" {
  value = module.nlb.dns_name
}

output "nlb_zone_id" {
  value = module.nlb.zone_id
}

output "target_group_arn" {
  value = module.nlb.target_groups["proxy"].arn
}

output "secreto_arn" {
  value = module.secreto.secret_arn
}

output "vpc_id" {
  value = module.vpc.vpc_id
}
